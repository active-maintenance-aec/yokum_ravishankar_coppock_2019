# yokum_ravishankar_coppock_2019/maintained/helpers.R
# Output: (none; sourced by every other script)
# Depends on: original/ (fetched by download_original.R)
# Description: Packages, paths, the analysis sample definition, and the two
#   estimators the paper uses, so that every script states the same thing.

library(here)
library(tidyverse)
library(estimatr)
library(broom)
library(knitr)

here::i_am("maintained/helpers.R")

data_dir <- here::here("original", "Replication Data")
out_dir <- here::here("maintained", "output")

dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

# Analysis sample ----
# The paper analyses the seven patrol districts (n = 1,922) and excludes the 1D
# station detail ("1Ds") and the four special units (NSID, NSID_2, SOD, SSD).
main_districts <- c("1D", "2D", "3D", "4D", "5D", "6D", "7D")

# Estimators ----
# Both estimators are weighted least squares with the inverse probability weights
# carried in the data, and HC2 standard errors, which is what the paper
# preregisters and what estimatr uses by default. The weights column is pulled out
# of the data first: lm_robust evaluates a weights argument inside the data frame,
# so passing the bare name of a column called "weights" is ambiguous.

fit_dim_ipw_hc2 <- function(outcomes, labels, data, se_type = "HC2") {
  wts <- data$weights
  map2(outcomes, labels, function(y_name, label) {
    fit <- lm_robust(reformulate("Z", y_name), data = data, weights = wts, se_type = se_type)
    # The constant is the control-arm mean, so its variance sums over control residuals
    # alone, and the difference sums over both arms. An outcome constant in control, or
    # in both arms, therefore has a variance of exactly 0, which estimatr >= 2.0.1
    # returns as NA; the published tables print (0.0).
    arm_constant <- map_lgl(c(0, 1), \(z) n_distinct(na.omit(data[[y_name]][data$Z == z])) == 1)
    constant_se <- if (arm_constant[1]) 0 else fit$std.error[["(Intercept)"]]
    exact_fit <- all(arm_constant)
    tibble(
      outcome = label,
      outcome_variable = y_name,
      estimate = coef(fit)[["Z"]],
      std_error = if (exact_fit) 0 else fit$std.error[["Z"]],
      p_value = fit$p.value[["Z"]],
      conf_low = if (exact_fit) coef(fit)[["Z"]] else fit$conf.low[["Z"]],
      conf_high = if (exact_fit) coef(fit)[["Z"]] else fit$conf.high[["Z"]],
      constant = coef(fit)[["(Intercept)"]],
      constant_se = constant_se,
      n = fit$nobs,
      r_squared = fit$r.squared
    )
  }) |>
    list_rbind()
}

# The paper's Eq. 1 writes the covariate-adjusted estimator as the pretreatment
# value of the outcome, indicators for the officer's major block, and officer race,
# gender and length of service. The sixteen published covariate-adjusted tables
# print a shorter list: the pretreatment outcome, gender, a three-category race
# variable and length of service, with no block indicators in any of them. Race,
# gender and length of service are not in the deposit and cannot be, because they
# would identify individual officers, so this adjustment uses the pretreatment
# outcome alone. That is the reduced specification the deposited figure scripts
# define in their formulae_OLS object, which they then never pass to a fit, and it
# is not the specification the published figures plot.
fit_ols_pretreatment_hc2 <- function(outcomes, pre_outcomes, labels, data, se_type = "HC2") {
  wts <- data$weights
  pmap(list(outcomes, pre_outcomes, labels), function(y_name, pre_name, label) {
    # Six of the outcomes never occurred in the pretreatment window, so their
    # pretreatment rate is exactly zero for all 1,922 officers. Such a covariate is
    # collinear with the intercept and comes back as NA: the adjustment is vacuous
    # for those six rather than wrong, and the figure plots what it always did. It
    # is pruned where it has no variation, which moves no estimate.
    adjust <- n_distinct(data[[pre_name]], na.rm = TRUE) > 1
    fit <- lm_robust(reformulate(if (adjust) c("Z", pre_name) else "Z", y_name),
                     data = data, weights = wts, se_type = se_type)
    # An outcome that never occurs is fitted exactly, so its variance is exactly 0,
    # which estimatr >= 2.0.1 returns as NA; set it as fit_dim_ipw_hc2() does.
    exact_fit <- n_distinct(data[[y_name]], na.rm = TRUE) == 1
    tibble(
      outcome = label,
      outcome_variable = y_name,
      estimate = coef(fit)[["Z"]],
      std_error = if (exact_fit) 0 else fit$std.error[["Z"]],
      p_value = fit$p.value[["Z"]],
      conf_low = if (exact_fit) coef(fit)[["Z"]] else fit$conf.low[["Z"]],
      conf_high = if (exact_fit) coef(fit)[["Z"]] else fit$conf.high[["Z"]],
      n = fit$nobs,
      r_squared = fit$r.squared
    )
  }) |>
    list_rbind()
}

# Table output ----
# Every table script writes the same pair: a CSV at full precision, which is what
# the ground truth reads and what a fresh run is diffed against, and a LaTeX
# version rounded the way the appendix rounds it, which is what the report shows.
# A cell rounds before it prints and drops the sign of zero. The serious-force constant in
# Tables C.11 and C.15 is zero up to floating-point noise, about 1e-14 on either side, so
# formatC() alone printed "-0.0" or "0.0" from one machine to the next (2026-12-07).
format_cell <- function(x, digits) {
  formatC(round(x, digits) + 0, format = "f", digits = digits, big.mark = ",")
}

write_dim_table <- function(tab, stem, caption) {
  write_csv(tab, file.path(out_dir, paste0(stem, ".csv")))

  display <- tab |>
    transmute(
      Outcome = outcome,
      Estimate = format_cell(estimate, 1),
      SE = paste0("(", format_cell(std_error, 1), ")"),
      Constant = format_cell(constant, 1),
      `Constant SE` = paste0("(", format_cell(constant_se, 1), ")"),
      N = formatC(n, format = "d", big.mark = ","),
      `R2` = format_cell(r_squared, 3)
    )

  kable(display, format = "latex", booktabs = TRUE, caption = caption, escape = TRUE) |>
    write_lines(file.path(out_dir, paste0(stem, ".tex")))

  print(tab)
}

# Blank a figure PDF's embedded timestamps ----
# R's pdf() device stamps /CreationDate and /ModDate with the wall clock, so an
# otherwise deterministic pipeline writes a different file on every run. The epoch
# string is the same width as what it replaces, which keeps the cross-reference byte
# offsets valid, and a file with no timestamp is left alone.
blank_pdf_timestamps <- function(path) {
  epoch <- charToRaw("D:19700101000000")
  raw_pdf <- readBin(path, "raw", file.size(path))
  hits <- grepRaw("D:[0-9]{14}", raw_pdf, all = TRUE)
  if (length(hits) == 0) return(invisible(path))
  for (h in hits) raw_pdf[h:(h + length(epoch) - 1L)] <- epoch
  writeBin(raw_pdf, path)
  invisible(path)
}
