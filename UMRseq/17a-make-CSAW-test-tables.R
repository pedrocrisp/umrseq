#!/usr/bin/env Rscript
##########

# Make the contrast tables for 17-csaw from the sample metadata table:
# every pairwise combination of the groups in the metadata 'group' column.
# Updated version of 11a-make_DMR_test_table.R, which took a plain list of groups.
#
# Usage:
#   Rscript 17a-make-CSAW-test-tables.R <sample_metadata.tsv> [output_prefix] [directions]
#
#   sample_metadata.tsv  the metadata table used by 17-csaw: tab-separated, with a
#                        header line and columns sample, group, replicate (others ignored)
#   output_prefix        path and start of the output file names (default: CSAW_tests)
#   directions           'both' (default, as in 11a): A.vs.B and B.vs.A for every pair
#                        'one': A.vs.B only, in metadata group order. csaw reports
#                        regions higher in either group, so one direction is enough;
#                        the reverse only swaps which group is sample1 (and the logFC sign)
#
# Outputs:
#   <output_prefix>_table.tsv  columns test_name, sample1, sample2 - 17-csaw's
#                              DMR_contrasts_table_file
#   <output_prefix>_list.txt   test_name only, no header - 17-csaw's contrasts_list
#
# Groups are used in the order they first appear in the metadata table.
#
# Example:
#   module load r/4.4.2-gfbf-2024a
#   Rscript ~/gitrepos/umrseq/UMRseq/17a-make-CSAW-test-tables.R \
#       analysis/bams_for_csaw/sample_metadata.tsv analysis/bams_for_csaw/CSAW_tests

suppressPackageStartupMessages(library(tidyverse))

args <- commandArgs(trailingOnly = TRUE)
print(args)
if (length(args) < 1) {
  stop("Usage: Rscript 17a-make-CSAW-test-tables.R <sample_metadata.tsv> [output_prefix] [both|one]")
}
sample_metadata_file <- args[1]
output_prefix <- if (length(args) >= 2) args[2] else "CSAW_tests"
directions <- if (length(args) >= 3) args[3] else "both"
if (!directions %in% c("both", "one")) {
  stop("directions must be 'both' or 'one', not '", directions, "'")
}

############ read the metadata table

# every column as text; strip stray whitespace / Windows \r
sample_metadata <- read_tsv(sample_metadata_file, col_types = cols(.default = col_character())) %>%
  mutate(across(everything(), trimws))

missing_cols <- setdiff(c("sample", "group", "replicate"), colnames(sample_metadata))
if (length(missing_cols) > 0) {
  stop("Metadata table ", sample_metadata_file, " is missing column(s): ",
       paste(missing_cols, collapse = ", "),
       "\nIt needs a header line with columns: sample, group, replicate")
}
if (any(is.na(sample_metadata$group) | sample_metadata$group == "")) {
  stop("Empty group value(s) in ", sample_metadata_file)
}

# groups in order of first appearance, with their number of replicates
group_summary <- sample_metadata %>%
  mutate(group = factor(group, levels = unique(group))) %>%
  count(group, name = "n_replicates") %>%
  mutate(group = as.character(group))

cat("\nGroups found:\n")
print(group_summary, n = Inf)

if (nrow(group_summary) < 2) {
  stop("Need at least 2 groups to make contrasts; found ", nrow(group_summary))
}
few_reps <- filter(group_summary, n_replicates < 2)
if (nrow(few_reps) > 0) {
  warning("Group(s) with fewer than 2 replicates - csaw/edgeR dispersion estimates will be ",
          "unreliable or fail: ", paste(few_reps$group, collapse = ", "))
}

############ group combinations

groups <- group_summary$group
test_combos <- as_tibble(t(combn(groups, 2)), .name_repair = ~ c("sample1", "sample2"))

if (directions == "both") {
  # reverse of every pair, after all the forward pairs (same order as 11a)
  test_combos_inverse <- test_combos %>% select(sample1 = sample2, sample2 = sample1)
  test_combos <- bind_rows(test_combos, test_combos_inverse)
}

# add test name
test_combos <- test_combos %>%
  mutate(test_name = paste0(sample1, ".vs.", sample2)) %>%
  select(test_name, sample1, sample2)

cat("\nContrasts (", directions, " direction", if (directions == "both") "s", "): ",
    nrow(test_combos), "\n", sep = "")
print(test_combos, n = Inf)

############ write

table_file <- paste0(output_prefix, "_table.tsv")
list_file <- paste0(output_prefix, "_list.txt")
dir.create(dirname(table_file), recursive = TRUE, showWarnings = FALSE)

write_tsv(test_combos, table_file)
write_tsv(select(test_combos, test_name), list_file, col_names = FALSE)

cat("\nWrote:\n  ", table_file, "\n  ", list_file, "\n", sep = "")
