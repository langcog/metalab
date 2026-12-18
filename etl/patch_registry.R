#!/usr/bin/env Rscript
# Metadata-only release: copy a staged release and refresh the registry's
# citation fields from metadata/datasets.yaml, leaving effect sizes and all
# other columns untouched (no sheet refetch, so no curator edits ride along).
#
# Usage: Rscript etl/patch_registry.R <from_stage_dir> <to_stage_dir>
#   e.g. Rscript etl/patch_registry.R etl/staging/v2026 etl/staging/v2026.2

suppressMessages({
  library(dplyr)
  library(arrow)
  library(yaml)
})

args <- commandArgs(trailingOnly = TRUE)
stopifnot(length(args) == 2)
from <- args[[1]]
to <- args[[2]]
cite_cols <- c("citation", "internal_citation", "full_citation")

dir.create(to, recursive = TRUE, showWarnings = FALSE)
invisible(file.copy(list.files(from, full.names = TRUE), to, overwrite = TRUE))

yml <- bind_rows(lapply(yaml.load_file("metadata/datasets.yaml"), \(x)
  as_tibble(lapply(x[c("short_name", cite_cols)], \(v) if (is.null(v)) "" else as.character(v)))))

patch <- function(df) {
  new <- df %>% select(-all_of(cite_cols)) %>%
    left_join(yml, by = "short_name") %>%
    select(all_of(names(df)))
  stopifnot(nrow(new) == nrow(df), !anyNA(new[cite_cols]))
  new
}

datasets <- read_parquet(file.path(from, "datasets.parquet"))
patched <- patch(datasets)
changed <- which(apply(datasets[cite_cols] != patched[cite_cols], 1, any))
stopifnot(identical(select(datasets, -all_of(cite_cols)),
                    select(patched, -all_of(cite_cols))))
for (i in changed) for (col in cite_cols) if (datasets[[col]][i] != patched[[col]][i])
  cat(sprintf("%s.%s:\n  - %s\n  + %s\n", patched$short_name[i], col,
              datasets[[col]][i], patched[[col]][i]))
write_parquet(patched, file.path(to, "datasets.parquet"))

rdata <- list.files(to, pattern = "\\.Rdata$", full.names = TRUE)
for (f in rdata) {
  env <- new.env()
  load(f, envir = env)
  env$dataset_info <- patch(env$dataset_info)
  save(list = ls(env), envir = env, file = f, version = 2)
}
cat(sprintf("patched %d dataset(s) into %s\n", length(changed), to))
