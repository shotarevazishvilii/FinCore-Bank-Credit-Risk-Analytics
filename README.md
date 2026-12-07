# FinCore Bank — Credit Portfolio & NPL Risk Analytics

![PostgreSQL](https://img.shields.io/badge/PostgreSQL-Supabase-336791?style=for-the-badge&logo=postgresql&logoColor=white)
![Power BI](https://img.shields.io/badge/Power%20BI-DAX%20%26%20Data%20Modeling-F2C811?style=for-the-badge&logo=powerbi&logoColor=black)
![Excel](https://img.shields.io/badge/Excel-Risk%20Thresholds-217346?style=for-the-badge&logo=microsoftexcel&logoColor=white)

## 📌 Executive Summary
An end-to-end banking risk analytics solution engineered to monitor a **$80.78M credit portfolio** across multiple loan products, borrower risk segments, and origination cohorts (as of snapshot date **2026-11-30**). 

The project simulates a real-world enterprise BI workflow: raw transactional and customer data is audited, deduplicated, and transformed in **PostgreSQL (Supabase)** into analytical views, integrated with an external **Excel** risk-appetite parameter table, and visualized in a two-page interactive **Power BI** executive dashboard.

---

## 🎯 Business Objectives
1. **Portfolio Health & Delinquency Aging:** Track loan distribution across standard banking aging buckets (`Current`, `PAR 1-30`, `PAR 31-60`, `PAR 61-90`, and `NPL 90+ DPD`).
2. **Product Risk Governance & ECL Provisioning:** Benchmark actual Non-Performing Loan (NPL) ratios against internal risk appetite thresholds and quantify Expected Credit Loss (ECL) capital reserves.
3. **Underwriting Sensitivity (DTI vs. Credit Score):** Identify high-default borrower intersections across Debt-to-Income (DTI) tiers and FICO credit score bands.
4. **Vintage Cohort Tracking:** Monitor how default rates season across quarterly origination cohorts (`2024-Q1` to `2026-Q4`).
5. **Early Warning Collections Watchlist:** Proactively flag active borrowers exhibiting consecutive late payments (`15–89 DPD`) before they roll into the `90+ DPD` NPL bucket.


## Recommendations
 
1. **Enforce a hard DTI cap at 45%.** Route any exception to senior credit approval. High-DTI loans are 12% of the book but produce about 39% of NPL.
2. **Decline or restructure the Poor-score + High-DTI combination.** It has a 23.8% NPL rate. For Poor-score borrowers with acceptable DTI, use lower limits and risk-based pricing instead of a blanket approval.
3. **Run a post-mortem on the Q4 2025 approvals.** Identify which policy exceptions drove the volume surge, restore the previous criteria, and set a volume guardrail so a single quarter cannot expand by 77% without a risk review.
4. **Tighten Consumer and Small Business underwriting first.** They carry about 61% of NPL and Consumer is close to its NPL limit. Options: lower maximum amounts and terms, higher pricing for weaker scores, and stricter income verification for Self-Employed and Unemployed applicants.
5. **Grow Mortgage selectively.** It has the lowest NPL (1.28%), is secured, and has the lowest provisioning rate, so shifting mix toward it improves portfolio quality.
6. **Act on the watchlist within 30 days.** Start collections outreach and offer payment plans before loans reach 60-90 DPD. The 55 flagged loans are the cheapest place to prevent new NPL.
7. **Monitor the 2026 vintages by months-on-book.** Compare each new cohort against the 2024-2025 curves at the same age before concluding that credit quality has recovered.
8. **Keep provisioning aligned with real exposure.** Current provisioning ($1.44M) covers about 53% of NPL amount. Re-base it on outstanding principal once that field is added to the model.
---

## 🏗️ Data Architecture & ETL Pipeline

```text
[Raw CSV Data] ──▶ [PostgreSQL / Supabase] ──▶ [Analytical Views] ──▶ [Power BI + DAX]
                    ├── 01_schema_definition      ├── vw_loan_master_analytical   ├── Executive Risk Overview
                    ├── 02_data_cleaning (ETL)    └── vw_early_warning_watchlist  └── Early Warning Watchlist
                    └── 03_risk_analysis                                             ▲
                                                                                     │
                                                                    [risk_thresholds.xlsx]
---

