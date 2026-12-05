#!/usr/bin/env python3
"""
Target Trial Emulation: Pediatric Oncology Survival Analysis
Demonstrates Python implementation of TTE with IPW and survival analysis
"""

import numpy as np
import pandas as pd
import statsmodels.api as sm
from scipy import stats
from sklearn.linear_model import LogisticRegression
from lifelines import CoxPHFitter, KaplanMeierFitter
from lifelines.statistics import logrank_test

np.random.seed(2026)

# =============================================================================
# 1. Generate Simulated EHR Data
# =============================================================================

def generate_ehr_data(n=3000):
    """Generate synthetic pediatric oncology EHR data."""
    
    data = pd.DataFrame({
        'patient_id': range(n),
        'age_at_dx': np.random.normal(8.5, 4.2, n),
        'female': np.random.binomial(1, 0.48, n),
        'cancer_type': np.random.choice(
            ['Leukemia', 'Lymphoma', 'Neuroblastoma', 'Sarcoma', 'CNS'],
            n, p=[0.35, 0.20, 0.15, 0.15, 0.15]
        ),
        'stage': np.random.choice(
            ['Localized', 'Regional', 'Distant'],
            n, p=[0.25, 0.35, 0.40]
        ),
        'comorbidity': np.random.poisson(1.5, n),
        'prior_tx': np.random.binomial(1, 0.25, n),
        'enroll_month': np.random.randint(1, 37, n)
    })
    
    # Treatment assignment (confounded by severity)
    data['prob_treatment'] = 1 / (1 + np.exp(-(
        -1.5 + 
        0.8 * (data['stage'] == 'Distant').astype(int) +
        0.5 * (data['cancer_type'] == 'Leukemia').astype(int) +
        0.3 * data['comorbidity'] - 
        0.02 * data['age_at_dx']
    )))
    
    data['treatment'] = np.random.binomial(1, data['prob_treatment'])
    
    # Outcome generation
    data['true_hazard'] = 0.08 * np.exp(
        np.log(0.65) * data['treatment'] +
        np.log(1.4) * (data['stage'] == 'Regional').astype(int) +
        np.log(2.1) * (data['stage'] == 'Distant').astype(int)
    )
    
    data['event_time'] = np.random.exponential(1 / data['true_hazard'])
    data['observed_time'] = np.minimum(data['event_time'], 36)
    data['event'] = (data['event_time'] <= 36).astype(int)
    
    return data


def apply_eligibility_criteria(df):
    """Apply target trial inclusion/exclusion criteria."""
    return df[
        (df['age_at_dx'] >= 2) & (df['age_at_dx'] <= 18) &
        (df['enroll_month'] >= 1) & (df['enroll_month'] <= 24) &
        (df['comorbidity'] <= 3)
    ].copy()


# =============================================================================
# 2. Propensity Score Estimation
# =============================================================================

def estimate_propensity_scores(df):
    """Fit logistic regression for propensity score estimation."""
    
    # Prepare design matrix
    X = pd.get_dummies(df[['age_at_dx', 'female', 'cancer_type', 
                            'stage', 'comorbidity', 'prior_tx']], 
                        drop_first=True)
    y = df['treatment']
    
    model = LogisticRegression(max_iter=1000, solver='lbfgs')
    model.fit(X, y)
    
    df['propensity_score'] = model.predict_proba(X)[:, 1]
    return df


# =============================================================================
# 3. Inverse Probability Weighting (IPW)
# =============================================================================

def calculate_ipw_weights(df, stabilized=True):
    """Calculate IPW weights for causal inference."""
    
    p_treatment = df['treatment'] * df['propensity_score'] + \
                  (1 - df['treatment']) * (1 - df['propensity_score'])
    
    if stabilized:
        p_treated = df['treatment'].mean()
        numerator = df['treatment'] * p_treated + (1 - df['treatment']) * (1 - p_treated)
        df['ipw_weight'] = numerator / p_treatment
    else:
        df['ipw_weight'] = df['treatment'] / df['propensity_score'] + \
                          (1 - df['treatment']) / (1 - df['propensity_score'])
    
    # Truncate extreme weights
    q99 = df['ipw_weight'].quantile(0.99)
    q01 = df['ipw_weight'].quantile(0.01)
    df['ipw_weight'] = df['ipw_weight'].clip(q01, q99)
    
    return df


# =============================================================================
# 4. Weighted Cox Proportional Hazards
# =============================================================================

def weighted_cox_regression(df):
    """Fit weighted Cox model for treatment effect estimation."""
    
    # Using lifelines with sample weights
    cph = CoxPHFitter()
    df_cox = df[['treatment', 'observed_time', 'event', 'ipw_weight']].copy()
    
    # Fit with IPW weights
    cph.fit(df_cox, duration_col='observed_time', 
            event_col='event', weights_col='ipw_weight',
            robust=True)
    
    return cph


# =============================================================================
# 5. Kaplan-Meier Survival Analysis
# =============================================================================

def kaplan_meier_analysis(df):
    """Generate Kaplan-Meier curves for treatment groups."""
    
    kmf_treatment = KaplanMeierFitter()
    kmf_control = KaplanMeierFitter()
    
    # Treatment group
    mask_t = df['treatment'] == 1
    kmf_treatment.fit(df.loc[mask_t, 'observed_time'], 
                       df.loc[mask_t, 'event'], label='Immunotherapy')
    
    # Control group
    mask_c = df['treatment'] == 0
    kmf_control.fit(df.loc[mask_c, 'observed_time'],
                   df.loc[mask_c, 'event'], label='Standard Chemo')
    
    # Log-rank test
    results = logrank_test(
        df.loc[mask_t, 'observed_time'], df.loc[mask_c, 'observed_time'],
        df.loc[mask_t, 'event'], df.loc[mask_c, 'event']
    )
    
    return kmf_treatment, kmf_control, results


# =============================================================================
# 6. Covariate Balance Assessment
# =============================================================================

def calculate_smd(df, var, weights=None):
    """Calculate standardized mean difference."""
    
    treated = df[df['treatment'] == 1]
    control = df[df['treatment'] == 0]
    
    if weights is not None:
        # Weighted means and variances
        from numpy import average
        from numpy import var as np_var
        
        treated_vals = treated[var].values
        control_vals = control[var].values
        treated_weights = weights[df['treatment'] == 1].values
        control_weights = weights[df['treatment'] == 0].values
        
        mean_t = average(treated_vals, weights=treated_weights)
        mean_c = average(control_vals, weights=control_weights)
        var_t = np.average((treated_vals - mean_t)**2, weights=treated_weights)
        var_c = np.average((control_vals - mean_c)**2, weights=control_weights)
    else:
        mean_t = treated[var].mean()
        mean_c = control[var].mean()
        var_t = treated[var].var(ddof=1)
        var_c = control[var].var(ddof=1)
    
    pooled_sd = np.sqrt((var_t + var_c) / 2)
    return (mean_t - mean_c) / pooled_sd if pooled_sd > 0 else 0


def assess_balance(df):
    """Compare covariate balance before and after weighting."""
    
    balance_vars = ['age_at_dx', 'female', 'comorbidity', 'prior_tx']
    
    results = []
    for var in balance_vars:
        crude_smd = calculate_smd(df, var, weights=None)
        weighted_smd = calculate_smd(df, var, weights=df['ipw_weight'])
        results.append({
            'variable': var,
            'crude_smd': crude_smd,
            'weighted_smd': weighted_smd
        })
    
    return pd.DataFrame(results)


# =============================================================================
# 7. Bootstrap Confidence Intervals
# =============================================================================

def bootstrap_hazard_ratio(df, n_bootstrap=500):
    """Bootstrap confidence intervals for hazard ratio."""
    
    hr_estimates = []
    n = len(df)
    
    for _ in range(n_bootstrap):
        # Resample with weights
        indices = np.random.choice(n, size=n, replace=True)
        boot_df = df.iloc[indices].copy()
        
        try:
            cph = CoxPHFitter()
            cph.fit(boot_df[['treatment', 'observed_time', 'event', 'ipw_weight']],
                   duration_col='observed_time', event_col='event',
                   weights_col='ipw_weight')
            hr_estimates.append(np.exp(cph.params_['treatment']))
        except:
            continue
    
    return {
        'mean_hr': np.mean(hr_estimates),
        'ci_lower': np.percentile(hr_estimates, 2.5),
        'ci_upper': np.percentile(hr_estimates, 97.5)
    }


# =============================================================================
# 8. Main Analysis Pipeline
# =============================================================================

def run_target_trial_emulation():
    """Complete target trial emulation analysis."""
    
    print("=" * 70)
    print("TARGET TRIAL EMULATION: PEDIATRIC ONCOLOGY")
    print("=" * 70)
    
    # Step 1: Generate and filter data
    print("\n1. GENERATING SIMULATED EHR DATA...")
    raw_data = generate_ehr_data(n=3000)
    eligible_data = apply_eligibility_criteria(raw_data)
    print(f"   Total EHR records: {len(raw_data):,}")
    print(f"   Trial-eligible: {len(eligible_data):,}")
    
    # Step 2: Propensity score estimation
    print("\n2. ESTIMATING PROPENSITY SCORES...")
    data = estimate_propensity_scores(eligible_data)
    print(f"   Treatment mean PS: {data[data['treatment']==1]['propensity_score'].mean():.3f}")
    print(f"   Control mean PS: {data[data['treatment']==0]['propensity_score'].mean():.3f}")
    
    # Step 3: IPW weights
    print("\n3. CALCULATING IPW WEIGHTS...")
    data = calculate_ipw_weights(data)
    print(f"   Weight range: [{data['ipw_weight'].min():.2f}, {data['ipw_weight'].max():.2f}]")
    
    # Step 4: Weighted Cox model
    print("\n4. WEIGHTED COX PROPORTIONAL HAZARDS MODEL...")
    cph = weighted_cox_regression(data)
    hr = np.exp(cph.params_['treatment'])
    hr_ci = np.exp(cph.confidence_intervals_.loc['treatment'].values)
    print(f"   Hazard Ratio: {hr:.3f}")
    print(f"   95% CI: [{hr_ci[0]:.3f}, {hr_ci[1]:.3f}]")
    
    # Step 5: Kaplan-Meier
    print("\n5. KAPLAN-MEIER SURVIVAL ANALYSIS...")
    km_t, km_c, lr_test = kaplan_meier_analysis(data)
    surv_12_t = km_t.survival_function_at_times(12).values[0]
    surv_12_c = km_c.survival_function_at_times(12).values[0]
    print(f"   12-month survival (Immunotherapy): {surv_12_t:.3f}")
    print(f"   12-month survival (Standard): {surv_12_c:.3f}")
    print(f"   Risk difference: {surv_12_t - surv_12_c:.3f}")
    print(f"   Log-rank p-value: {lr_test.p_value:.4f}")
    
    # Step 6: Covariate balance
    print("\n6. COVARIATE BALANCE ASSESSMENT...")
    balance = assess_balance(data)
    for _, row in balance.iterrows():
        status = "✓" if abs(row['weighted_smd']) < 0.1 else "⚠"
        print(f"   {status} {row['variable']:20s} | SMD: {row['crude_smd']:+.3f} → {row['weighted_smd']:+.3f}")
    
    # Step 7: Bootstrap CI
    print("\n7. BOOTSTRAP CONFIDENCE INTERVALS...")
    boot_ci = bootstrap_hazard_ratio(data, n_bootstrap=200)
    print(f"   HR (bootstrap mean): {boot_ci['mean_hr']:.3f}")
    print(f"   95% CI: [{boot_ci['ci_lower']:.3f}, {boot_ci['ci_upper']:.3f}]")
    
    # Summary
    print("\n" + "=" * 70)
    print("SUMMARY")
    print("=" * 70)
    print(f"Population: Pediatric cancer patients (N={len(data):,})")
    print(f"Treatment: Immunotherapy vs. Standard Chemotherapy")
    print(f"Causal Effect (HR): {hr:.3f} (95% CI: {hr_ci[0]:.3f}-{hr_ci[1]:.3f})")
    print(f"12-month Survival Benefit: {(surv_12_t - surv_12_c)*100:.1f} percentage points")
    print("=" * 70)
    
    return {
        'hazard_ratio': hr,
        'ci': hr_ci,
        'survival_benefit': surv_12_t - surv_12_c,
        'data': data
    }


if __name__ == "__main__":
    results = run_target_trial_emulation()
