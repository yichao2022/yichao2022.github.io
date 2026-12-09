# Target Trial Emulation: Causal Inference for Observational Data
# Author: Yichao Jin
# Description: R code demonstrating target trial emulation framework
# using propensity score matching and survival analysis

library(tidyverse)
library(survival)
library(MatchIt)
library(splines)

# =============================================================================
# 1. Data Preparation: Clone-Censor-Weight Framework
# =============================================================================

# Simulate observational data (e.g., Medicare/Medicaid claims)
set.seed(42)
n <- 5000

data <- tibble(
  patient_id = 1:n,
  # Baseline characteristics
  age = rnorm(n, 65, 10),
  female = rbinom(n, 1, 0.55),
  prior_hospitalization = rbinom(n, 1, 0.30),
  comorbidity_count = rpois(n, 2),
  region = sample(c("Northeast", "South", "Midwest", "West"), n, replace = TRUE),
  
  # Treatment assignment (e.g., Medicaid expansion eligibility)
  treatment = rbinom(n, 1, plogis(-0.5 + 0.02 * age - 0.3 * female + 0.4 * prior_hospitalization)),
  
  # Outcome: Time to event (e.g., hospitalization)
  event_time = rexp(n, rate = 0.1 + 0.02 * treatment + 0.001 * comorbidity_count),
  censored = rbinom(n, 1, 0.3),
  observed_time = ifelse(censored == 1, runif(n, 0, event_time), event_time),
  event = ifelse(censored == 1, 0, 1)
) %>%
  mutate(
    # Create clones for target trial emulation
    eligibility_date = runif(n, 0, 12),  # months from baseline
    follow_up_start = eligibility_date,
    follow_up_end = follow_up_start + observed_time
  )

# =============================================================================
# 2. Propensity Score Estimation
# =============================================================================

# Fit logistic regression for propensity scores
ps_model <- glm(
  treatment ~ age + female + prior_hospitalization + comorbidity_count + region,
  family = binomial(link = "logit"),
  data = data
)

data$propensity_score <- predict(ps_model, type = "response")

# Check propensity score distribution
cat("Propensity Score Summary:\n")
print(summary(data$propensity_score))

# =============================================================================
# 3. Matching: Inverse Probability of Treatment Weighting (IPTW)
# =============================================================================

# Calculate stabilized weights
data <- data %>%
  mutate(
    weight_treated = treatment / propensity_score,
    weight_control = (1 - treatment) / (1 - propensity_score),
    iptw_weight = treatment * weight_treated + (1 - treatment) * weight_control
  )

# Truncate extreme weights (robustness check)
data$iptw_weight_truncated <- pmin(pmax(data$iptw_weight, quantile(data$iptw_weight, 0.01)), 
                                   quantile(data$iptw_weight, 0.99))

cat("\nStabilized IPTW Summary:\n")
print(summary(data$iptw_weight))

# =============================================================================
# 4. Target Trial Emulation: Clone-Censor-Weight
# =============================================================================

# Create clones for each patient at each eligible time point
clones <- data %>%
  crossing(trial_time = seq(0, 12, by = 3)) %>%  # 3-month intervals
  filter(eligibility_date <= trial_time) %>%
  mutate(
    # Censor patients when they deviate from protocol
    is_cloned = 1,
    time_since_clone = follow_up_end - trial_time,
    censored_clone = ifelse(time_since_clone < 0, 1, 0),
    # Weight for artificial censoring
    clone_weight = ifelse(censored_clone == 1, 0, 1)
  )

# =============================================================================
# 5. Survival Analysis: Cox Proportional Hazards
# =============================================================================

# Unweighted Cox model (naive estimate)
cox_unweighted <- coxph(
  Surv(observed_time, event) ~ treatment + age + female + comorbidity_count,
  data = data
)

cat("\n=== Unweighted Cox Model (Naive) ===\n")
print(summary(cox_unweighted))

# Weighted Cox model (causal estimate)
cox_weighted <- coxph(
  Surv(observed_time, event) ~ treatment,
  data = data,
  weights = iptw_weight_truncated,
  robust = TRUE
)

cat("\n=== Weighted Cox Model (Causal - IPTW) ===\n")
print(summary(cox_weighted))

# =============================================================================
# 6. Hazard Ratio and Confidence Intervals
# =============================================================================

hr_unweighted <- exp(coef(cox_unweighted)["treatment"])
hr_weighted <- exp(coef(cox_weighted)["treatment"])

cat("\n=== Hazard Ratio Comparison ===\n")
cat(sprintf("Unweighted HR: %.3f\n", hr_unweighted))
cat(sprintf("Weighted HR (Causal): %.3f\n", hr_weighted))
cat(sprintf("Bias reduction: %.1f%%\n", 100 * (1 - hr_weighted/hr_unweighted)))

# =============================================================================
# 7. Survival Curves: Kaplan-Meier by Treatment Group
# =============================================================================

# Unweighted survival curves
fit_unweighted <- survfit(
  Surv(observed_time, event) ~ treatment,
  data = data
)

cat("\n=== Survival Probability at 12 Months ===\n")
cat(sprintf("Control: %.3f\n", summary(fit_unweighted, times = 12)$surv[1]))
cat(sprintf("Treated: %.3f\n", summary(fit_unweighted, times = 12)$surv[2]))

# =============================================================================
# 8. Sensitivity Analysis: E-value
# =============================================================================

calculate_evalue <- function(hr) {
  # E-value for hazard ratio (VanderWeele & Ding, 2017)
  e_val <- hr + sqrt(hr * (hr - 1))
  return(e_val)
}

e_value <- calculate_evalue(hr_weighted)
cat("\n=== Sensitivity Analysis ===\n")
cat(sprintf("E-value: %.2f\n", e_value))
cat("Interpretation: An unmeasured confounder would need to be associated with both treatment and outcome by a factor of", 
    round(e_value, 2), "to fully explain the observed association.\n")

# =============================================================================
# 9. Model Diagnostics
# =============================================================================

# Check propensity score balance
balance_table <- data %>%
  group_by(treatment) %>%
  summarise(
    across(c(age, female, prior_hospitalization, comorbidity_count), 
           list(mean = mean, sd = sd))
  )

cat("\n=== Covariate Balance by Treatment Group ===\n")
print(balance_table)

# =============================================================================
# 10. Output Summary
# =============================================================================

cat("\n" + rep("=", 70) + "\n")
cat("TARGET TRIAL EMULATION SUMMARY\n")
cat(rep("=", 70) + "\n")
cat(sprintf("Sample size: %d\n", n))
cat(sprintf("Treatment group: %d (%.1f%%)\n", sum(data$treatment), 100*mean(data$treatment)))
cat(sprintf("Events: %d (%.1f%%)\n", sum(data$event), 100*mean(data$event)))
cat(sprintf("Hazard Ratio (IPTW): %.3f (95%% CI: %.3f - %.3f)\n", 
            hr_weighted,
            exp(confint(cox_weighted)[1, 1]),
            exp(confint(cox_weighted)[1, 2])))
cat(rep("=", 70) + "\n")
