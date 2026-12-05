# Target Trial Emulation for Pediatric Oncology
# Using EHR Data to Emulate a Hypothetical RCT
# Author: Yichao Jin

library(tidyverse)
library(survival)
library(survminer)
library(MatchIt)
library(sandwich)
library(lmtest)

# =============================================================================
# 1. Simulate EHR Data for Pediatric Cancer Patients
# =============================================================================

set.seed(2026)
n <- 3000

# Baseline patient characteristics from EHR
ehr_data <- tibble(
  patient_id = 1:n,
  age_at_diagnosis = rnorm(n, 8.5, 4.2),  # pediatric age
  female = rbinom(n, 1, 0.48),
  race_ethnicity = sample(c("White", "Black", "Hispanic", "Asian", "Other"), n, 
                          prob = c(0.45, 0.15, 0.22, 0.12, 0.06), replace = TRUE),
  cancer_type = sample(c("Leukemia", "Lymphoma", "Neuroblastoma", 
                         "Sarcoma", "CNS"), n, prob = c(0.35, 0.20, 0.15, 0.15, 0.15), replace = TRUE),
  stage_at_diagnosis = sample(c("Localized", "Regional", "Distant"), n, 
                              prob = c(0.25, 0.35, 0.40), replace = TRUE),
  comorbidity_score = rpois(n, 1.5),
  prior_treatment = rbinom(n, 1, 0.25),
  enrollment_month = sample(1:36, n, replace = TRUE)  # rolling enrollment
)

# Treatment assignment based on clinician judgment (confounded)
ehr_data <- ehr_data %>%
  mutate(
    # Treatment probability varies by cancer severity and patient characteristics
    prob_treatment = plogis(
      -1.5 + 
      0.8 * (stage_at_diagnosis == "Distant") + 
      0.5 * (cancer_type == "Leukemia") +
      0.3 * comorbidity_score -
      0.02 * age_at_diagnosis +
      0.1 * prior_treatment
    ),
    # Target trial: New immunotherapy protocol vs. standard chemotherapy
    treatment = rbinom(n, 1, prob_treatment),
    
    # Outcome: Time to progression-free survival endpoint (months)
    baseline_hazard = 0.08,
    hazard_ratio_trt = 0.65,  # 35% risk reduction
    hazard_ratio_stage_regional = 1.4,
    hazard_ratio_stage_distant = 2.1,
    
    true_hazard = baseline_hazard * 
      (treatment * hazard_ratio_trt + (1-treatment) * 1) *
      ifelse(stage_at_diagnosis == "Regional", hazard_ratio_stage_regional,
             ifelse(stage_at_diagnosis == "Distant", hazard_ratio_stage_distant, 1)),
    
    event_time = rexp(n, rate = true_hazard),
    
    # Administrative censoring at 36 months
    observed_time = pmin(event_time, 36),
    event = as.numeric(event_time <= 36)
  )

# =============================================================================
# 2. Define Target Trial Eligibility Criteria
# =============================================================================

# Mimic RCT inclusion/exclusion criteria
trial_eligible <- ehr_data %>%
  filter(
    # Inclusion: Newly diagnosed, no prior immunotherapy
    age_at_diagnosis >= 2 & age_at_diagnosis <= 18,
    enrollment_month >= 1 & enrollment_month <= 24,  # trial enrollment window
    # Exclusion: Severe comorbidities
    comorbidity_score <= 3
  ) %>%
  mutate(
    trial_eligible = 1,
    # Create "clones" at each eligibility time point (monthly)
    clone_id = patient_id,
    time_0 = enrollment_month
  )

# =============================================================================
# 3. Propensity Score Model for Treatment Assignment
# =============================================================================

# Fit propensity score model using pre-treatment covariates
ps_model <- glm(
  treatment ~ age_at_diagnosis + female + race_ethnicity + 
    cancer_type + stage_at_diagnosis + comorbidity_score + prior_treatment,
  family = binomial(link = "logit"),
  data = trial_eligible
)

trial_eligible$propensity_score <- predict(ps_model, type = "response")

# Check overlap
cat("Propensity Score Distribution by Treatment:\n")
print(trial_eligible %>%
        group_by(treatment) %>%
        summarise(
          n = n(),
          ps_mean = mean(propensity_score),
          ps_sd = sd(propensity_score),
          ps_min = min(propensity_score),
          ps_max = max(propensity_score)
        ))

# =============================================================================
# 4. Inverse Probability of Treatment Weighting (IPTW)
# =============================================================================

# Calculate stabilized IPTW weights
trial_eligible <- trial_eligible %>%
  mutate(
    # Probability of observed treatment
    p_treatment = treatment * propensity_score + (1-treatment) * (1-propensity_score),
    
    # Marginal probability of treatment (for stabilization)
    p_treated = mean(treatment),
    p_control = 1 - p_treated,
    
    # Stabilized weight
    numerator = treatment * p_treated + (1-treatment) * p_control,
    iptw_weight = numerator / p_treatment
  )

# Truncate extreme weights at 1st and 99th percentiles
weight_99 <- quantile(trial_eligible$iptw_weight, 0.99)
weight_01 <- quantile(trial_eligible$iptw_weight, 0.01)

trial_eligible$iptw_weight_truncated <- pmin(pmax(trial_eligible$iptw_weight, weight_01), weight_99)

cat("\nIPTW Weight Distribution:\n")
print(summary(trial_eligible$iptw_weight_truncated))

# =============================================================================
# 5. Weighted Cox Proportional Hazards Model
# =============================================================================

# Fit weighted Cox model for causal effect estimation
cox_weighted <- coxph(
  Surv(observed_time, event) ~ treatment,
  data = trial_eligible,
  weights = iptw_weight_truncated,
  robust = TRUE,  # sandwich variance estimator
  cluster = patient_id  # account for clustering
)

cat("\n=== Weighted Cox Model Results ===\n")
print(summary(cox_weighted))

# Extract hazard ratio and confidence interval
hr_estimate <- exp(coef(cox_weighted))
hr_ci <- exp(confint(cox_weighted))
cat(sprintf("\nHazard Ratio: %.3f (95%% CI: %.3f - %.3f)\n", 
            hr_estimate, hr_ci[1], hr_ci[2]))

# =============================================================================
# 6. Clone-Censor-Weight for Time-Varying Treatments
# =============================================================================

# Create clones for patients with treatment switching
# (Simplified: assume no switching for this example)
clones_data <- trial_eligible %>%
  mutate(
    # Define clone weights based on inverse probability of censoring
    censored = as.numeric(observed_time < 36 & event == 0),
    # If censored, weight inversely by probability of remaining uncensored
    prob_uncensored = 1 - pweibull(observed_time, shape = 2, scale = 30),
    clone_weight = ifelse(censored == 1, 1/prob_uncensored, 1)
  )

# =============================================================================
# 7. Kaplan-Meier Curves: Crude vs. Weighted
# =============================================================================

# Unweighted (naive) survival curves
km_crude <- survfit(Surv(observed_time, event) ~ treatment, data = trial_eligible)

# Calculate weighted survival curves
km_weighted <- survfit(
  Surv(observed_time, event) ~ treatment,
  data = trial_eligible,
  weights = iptw_weight_truncated
)

# Compare survival at 12 months
surv_12_crude <- summary(km_crude, times = 12)$surv
surv_12_weighted <- summary(km_weighted, times = 12)$surv

cat("\n=== Survival Probability at 12 Months ===\n")
cat(sprintf("Standard Chemo (unweighted): %.3f\n", surv_12_crude[1]))
cat(sprintf("Immunotherapy (unweighted): %.3f\n", surv_12_crude[2]))
cat(sprintf("Standard Chemo (weighted): %.3f\n", surv_12_weighted[1]))
cat(sprintf("Immunotherapy (weighted): %.3f\n", surv_12_weighted[2]))
cat(sprintf("Risk Difference (weighted): %.3f\n", surv_12_weighted[2] - surv_12_weighted[1]))

# =============================================================================
# 8. Covariate Balance Assessment
# =============================================================================

# Calculate standardized mean differences before and after weighting
std_mean_diff <- function(x, treatment, weights = NULL) {
  if (is.null(weights)) {
    treated_mean <- mean(x[treatment == 1])
    control_mean <- mean(x[treatment == 0])
    pooled_sd <- sqrt((var(x[treatment == 1]) + var(x[treatment == 0])) / 2)
  } else {
    treated_mean <- weighted.mean(x[treatment == 1], weights[treatment == 1])
    control_mean <- weighted.mean(x[treatment == 0], weights[treatment == 0])
    pooled_sd <- sqrt((Hmisc::wtd.var(x[treatment == 1], weights[treatment == 1]) +
                         Hmisc::wtd.var(x[treatment == 0], weights[treatment == 0])) / 2)
  }
  return((treated_mean - control_mean) / pooled_sd)
}

balance_vars <- c("age_at_diagnosis", "female", "comorbidity_score", "prior_treatment")

cat("\n=== Covariate Balance (Standardized Mean Differences) ===\n")
cat("Variable\t\t\tCrude\t\tWeighted\n")
for (var in balance_vars) {
  crude_smd <- std_mean_diff(trial_eligible[[var]], trial_eligible$treatment)
  weighted_smd <- std_mean_diff(trial_eligible[[var]], trial_eligible$treatment, 
                                 trial_eligible$iptw_weight_truncated)
  cat(sprintf("%-20s\t%.3f\t\t%.3f\n", var, crude_smd, weighted_smd))
}

# =============================================================================
# 9. Sensitivity Analysis: E-value for Unmeasured Confounding
# =============================================================================

calculate_evalue <- function(hr) {
  # VanderWeele & Ding (2017) E-value for hazard ratio
  e_val <- hr + sqrt(hr * (hr - 1))
  return(e_val)
}

hr_observed <- hr_estimate
e_value <- calculate_e_value(hr_observed)

cat("\n=== Sensitivity Analysis ===\n")
cat(sprintf("Observed Hazard Ratio: %.3f\n", hr_observed))
cat(sprintf("E-value: %.2f\n", e_value))
cat("Interpretation: An unmeasured confounder associated with both\n")
cat(sprintf("treatment and outcome by RR = %.2f could explain away the observed effect.\n", e_value))

# =============================================================================
# 10. Summary Statistics
# =============================================================================

cat("\n" + rep("=", 70) + "\n")
cat("TARGET TRIAL EMULATION SUMMARY\n")
cat("Clinical Context: Pediatric Oncology\n")
cat(rep("=", 70) + "\n")
cat(sprintf("Total patients in EHR: %d\n", nrow(ehr_data)))
cat(sprintf("Trial-eligible patients: %d\n", nrow(trial_eligible)))
cat(sprintf("  - Standard chemotherapy: %d (%.1f%%)\n", 
            sum(trial_eligible$treatment == 0), 
            100 * mean(trial_eligible$treatment == 0)))
cat(sprintf("  - Immunotherapy protocol: %d (%.1f%%)\n", 
            sum(trial_eligible$treatment == 1), 
            100 * mean(trial_eligible$treatment == 1)))
cat(sprintf("Events (progression/death): %d (%.1f%%)\n", 
            sum(trial_eligible$event), 
            100 * mean(trial_eligible$event)))
cat(sprintf("Median follow-up: %.1f months\n", 
            median(trial_eligible$observed_time)))
cat("\n=== Causal Effect Estimate ===\n")
cat(sprintf("Hazard Ratio (IPTW): %.3f\n", hr_estimate))
cat(sprintf("95%% CI: %.3f - %.3f\n", hr_ci[1], hr_ci[2]))
cat(sprintf("Absolute Risk Difference at 12mo: %.1f%%\n", 
            100 * (surv_12_weighted[2] - surv_12_weighted[1])))
cat(rep("=", 70) + "\n")
