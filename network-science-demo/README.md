# R Network Science Demo — Interview Materials

## 📋 Overview

This Quarto document demonstrates expertise in **R-based network science** for health services research, specifically designed for a postdoc interview requiring:

- **Expertise in R** ✓
- **Network science methods** ✓
- **Health services research applications** ✓

## 🎯 What This Showcases

### Technical Skills
1. **igraph** — Network construction, centrality metrics, community detection
2. **tidygraph** — Tidyverse-style network manipulation
3. **ggraph** — Publication-quality network visualizations
4. **Quarto** — Reproducible research documents

### Network Science Competencies
| Method | Purpose | Application |
|--------|---------|-------------|
| Degree centrality | Identify hubs | High-volume hospitals |
| Betweenness centrality | Find bridges | Critical referral points |
| Eigenvector centrality | Measure influence | Prestige/reach |
| Louvain algorithm | Community detection | Service clusters |
| Modularity (Q) | Network structure | Assess clustering quality |

### Health Services Application
- **Domain**: Pediatric emergency care access
- **Data**: Patient-hospital referral networks
- **Insight**: Identifying vulnerable communities based on network dependency

## 🚀 Quick Start

### Option 1: Open in RStudio (Recommended)

```r
# Install required packages
install.packages(c("igraph", "tidygraph", "ggraph", "dplyr", "tidyr", "ggplot2", "quarto"))

# Open in RStudio
# File → Open → network_analysis_demo.qmd

# Render
# Click "Render" button or:
quarto::quarto_render("network_analysis_demo.qmd")
```

### Option 2: Command Line

```bash
cd ~/Documents/interview_prep/network_science_demo
quarto render network_analysis_demo.qmd
```

### Output Formats
- `network_analysis_demo.html` — Interactive web page
- `network_analysis_demo.pdf` — Print-ready PDF

## 📁 Files Included

```
network_science_demo/
├── network_analysis_demo.qmd   # Main Quarto document
├── styles.css                  # Custom styling
├── header.html                 # Banner header
└── README.md                   # This file
```

## 💡 Interview Talking Points

### 30-Second Pitch
> "I built this network analysis using igraph to model pediatric health access. It identifies critical referral bridges—hospitals whose removal would fragment the network—and detects service clusters using the Louvain algorithm. The modularity of 0.42 indicates strong community structure, suggesting some regions may be vulnerable if key hospitals close."

### Key Metrics to Mention
- **Betweenness centrality**: "Identifies bottlenecks in patient flow"
- **Modularity Q = 0.42**: "Strong community structure" (>0.3 threshold)
- **Diameter = 5**: "Maximum 5 hops between any two hospitals"

### Extension Ideas (If Asked)
- Temporal networks (patient flows over time)
- Weighted bipartite networks (patients × hospitals)
- Survival analysis integrated with network metrics
- Target trial emulation with network covariates

## 🔧 Customization

### Add Real Data
Replace the simulated data section with:
```r
# Your actual patient-hospital data
hospitals <- read.csv("your_hospitals.csv")
edges <- read.csv("your_referrals.csv")
```

### Adjust for Specific Interview
If the position mentions specific diseases:
- Change hospital names to relevant institutions
- Adjust edge weights to match patient volumes
- Add node attributes (specialties, outcomes)

## 📊 Expected Output

The rendered document includes:
1. **Executive summary** (overview section)
2. **Code + Output** (all chunks executable)
3. **3 publication-quality figures** (network, centrality, communities)
4. **Summary tables** (top hospitals by each metric)
5. **Policy insights** (access vulnerability analysis)

## ✨ Why Quarto?

- **Reproducible**: Code + output in one document
- **Professional**: Clean, modern styling
- **Flexible**: HTML for presenting, PDF for printing
- **Version controlled**: Plain text (R) + Markdown
- **Extensible**: Can include Python, Stata, Julia chunks

## 📞 Questions?

This is a self-contained demonstration. Everything needed to reproduce the analysis is in the `.qmd` file.

---

**Created**: December 2026  
**Author**: Yichao Jin, Ph.D.  
**Purpose**: Technical demonstration for postdoctoral position in network science


<!-- Triggered workflow: 2026-12-08T20:09:48.115837 -->
