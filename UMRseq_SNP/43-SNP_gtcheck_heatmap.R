#!/usr/bin/env Rscript

##################################################
## Turn bcftools gtcheck pairwise counts into a sample x sample discordance
## matrix (fraction of differing genotypes at sites where both samples are
## called), a clustered heatmap, and a per-sample summary of nearest samples
## and, with a groups file, whether each sample is closest to its labelled group.
##
## Usage: Rscript 43-SNP_gtcheck_heatmap.R <pairs.tsv> <sample_groups.tsv|none> <min_sites> <out_prefix>
##
##   pairs.tsv          columns sample1, sample2, n_diff, n_sites (from 43-SNP_gtcheck.sh)
##   sample_groups.tsv  header line with columns 'sample' and 'group' (others ignored), or 'none'
##   min_sites          pairs compared at fewer sites than this are treated as unknown (NA)
##   out_prefix         output path prefix
##
## Outputs:
##   <out_prefix>.discordance_matrix.tsv   sample x sample discordance (NA = too few sites)
##   <out_prefix>.sample_summary.tsv       per sample: 3 nearest samples, and group checks
##   <out_prefix>.group_discordance.tsv    group x group median discordance (with groups only)
##   <out_prefix>.heatmap.pdf              page 1 full scale, page 2 capped at LOW_CAP to show
##                                         structure within lines, page 3 colour keys
##
## Base R only (no packages to install).
##################################################

args <- commandArgs(trailingOnly = TRUE)
if (length(args) != 4) {
    stop("Usage: Rscript 43-SNP_gtcheck_heatmap.R <pairs.tsv> <sample_groups.tsv|none> <min_sites> <out_prefix>")
}
pairs_file  <- args[1]
groups_file <- args[2]
min_sites   <- as.numeric(args[3])
out_prefix  <- args[4]

# colour scale cap for heatmap page 2: differences between samples of the same
# inbred line are small (mostly genotyping error), so on the full scale they
# all look the same. Page 2 caps the scale here to show that structure
LOW_CAP <- 0.05

# a sample closest to its own group is still flagged CHECK_intermediate when its
# median discordance to its own group is more than this fraction of that to the
# closest other group. Correct inbred samples sit near 0 (genotyping error only);
# a 50:50 mixture or F1 with another line is about 0.5
INTERMEDIATE_RATIO <- 0.2

########## Pairwise table -> matrix #################

pairs <- read.delim(pairs_file, header = TRUE, stringsAsFactors = FALSE,
                    colClasses = c("character", "character", "numeric", "numeric"))
if (any(pairs$n_diff > pairs$n_sites)) {
    stop("n_diff > n_sites for some pairs - gtcheck columns were probably misread")
}
pairs$frac <- ifelse(pairs$n_sites >= min_sites & pairs$n_sites > 0,
                     pairs$n_diff / pairs$n_sites, NA)

samples <- sort(unique(c(pairs$sample1, pairs$sample2)))
n <- length(samples)
cat("Samples:", n, "\n")
cat("Pairs:", nrow(pairs), "\n")
cat("Sites compared per pair: min", min(pairs$n_sites), "median", median(pairs$n_sites),
    "max", max(pairs$n_sites), "\n")
n_low <- sum(is.na(pairs$frac))
cat("Pairs with fewer than", min_sites, "sites compared (set to NA):", n_low, "\n")

m <- matrix(NA_real_, n, n, dimnames = list(samples, samples))
i1 <- match(pairs$sample1, samples)
i2 <- match(pairs$sample2, samples)
m[cbind(i1, i2)] <- pairs$frac
m[cbind(i2, i1)] <- pairs$frac
diag(m) <- 0

write.table(data.frame(sample = samples, round(m, 5), check.names = FALSE),
            paste0(out_prefix, ".discordance_matrix.tsv"),
            sep = "\t", quote = FALSE, row.names = FALSE, na = "NA")

cat("Discordance (all pairs): min", signif(min(m[upper.tri(m)], na.rm = TRUE), 3),
    "median", signif(median(m[upper.tri(m)], na.rm = TRUE), 3),
    "max", signif(max(m[upper.tri(m)], na.rm = TRUE), 3), "\n")

########## Groups #################

if (groups_file != "none") {
    gr <- read.delim(groups_file, header = TRUE, stringsAsFactors = FALSE, colClasses = "character")
    if (!all(c("sample", "group") %in% colnames(gr))) {
        stop("Groups file needs a header line with columns 'sample' and 'group'")
    }
    if (any(duplicated(gr$sample))) {
        stop("Samples listed more than once in groups file: ",
             paste(unique(gr$sample[duplicated(gr$sample)]), collapse = ", "))
    }
    not_in_vcf <- setdiff(gr$sample, samples)
    if (length(not_in_vcf) > 0) {
        cat("WARNING:", length(not_in_vcf), "sample(s) in groups file but not in the VCF:",
            paste(not_in_vcf, collapse = ", "), "\n")
    }
    group <- gr$group[match(samples, gr$sample)]
    no_group <- samples[is.na(group)]
    if (length(no_group) > 0) {
        cat("WARNING:", length(no_group), "sample(s) not in groups file (group 'unassigned'):",
            paste(no_group, collapse = ", "), "\n")
    }
    group[is.na(group)] <- "unassigned"
} else {
    group <- NULL
}

########## Per-sample summary #################

nearest_cols <- function(i) {
    d <- unname(m[i, ])
    d[i] <- NA
    # up to 3 nearest; NA where a sample has fewer than 3 pairs with enough sites
    o <- order(d, na.last = NA)[1:3]
    nm <- samples[o]
    fr <- signif(d[o], 3)
    out <- list(nearest1 = nm[1], frac1 = fr[1],
                nearest2 = nm[2], frac2 = fr[2],
                nearest3 = nm[3], frac3 = fr[3])
    if (!is.null(group)) out$nearest1_group <- group[o[1]]
    out
}

summ <- do.call(rbind, lapply(seq_len(n), function(i) {
    row <- data.frame(sample = samples[i], stringsAsFactors = FALSE)
    if (!is.null(group)) row$group <- group[i]
    row$n_pairs_ok <- sum(!is.na(m[i, -i]))
    row <- cbind(row, as.data.frame(nearest_cols(i), stringsAsFactors = FALSE))

    if (!is.null(group)) {
        d <- m[i, ]
        d[i] <- NA
        # median discordance to each group's members (excluding this sample)
        grp_med <- tapply(d, group, function(x) if (all(is.na(x))) NA else median(x, na.rm = TRUE))
        grp_med <- grp_med[names(grp_med) != "unassigned"]
        own <- if (group[i] %in% names(grp_med)) grp_med[[group[i]]] else NA
        others <- grp_med[names(grp_med) != group[i] & !is.na(grp_med)]
        best <- if (any(!is.na(grp_med))) names(which.min(grp_med)) else NA

        row$median_frac_own_group <- signif(own, 3)
        row$closest_other_group <- if (length(others)) names(which.min(others)) else NA
        row$median_frac_closest_other <- if (length(others)) signif(min(others), 3) else NA
        # near 0 for a sample that matches its own group; near 1 or above when it is
        # as close to (or closer to) another group - e.g. a swap, mixture or outcross
        row$own_to_other_ratio <- if (length(others) && !is.na(own) && min(others) > 0)
            signif(own / min(others), 3) else NA
        row$best_group <- best
        row$status <- if (group[i] == "unassigned") {
            "UNASSIGNED"
        } else if (row$n_pairs_ok == 0) {
            "TOO_FEW_SITES"
        } else if (is.na(own)) {
            "NO_GROUP_MATES"
        } else if (best == group[i] && !is.na(row$own_to_other_ratio) &&
                   row$own_to_other_ratio > INTERMEDIATE_RATIO) {
            paste0("CHECK_intermediate_with_", row$closest_other_group)
        } else if (best == group[i]) {
            "OK"
        } else {
            paste0("CHECK_closer_to_", best)
        }
    }
    row
}))

if (!is.null(group)) {
    # problems first, then the samples least clearly matching their own group
    summ <- summ[order(summ$status == "OK", -replace(summ$own_to_other_ratio,
                                                      is.na(summ$own_to_other_ratio), Inf)), ]
} else {
    # samples furthest from their nearest neighbour first
    summ <- summ[order(-summ$frac1), ]
}
write.table(summ, paste0(out_prefix, ".sample_summary.tsv"),
            sep = "\t", quote = FALSE, row.names = FALSE, na = "NA")

########## Group x group summary #################

if (!is.null(group)) {
    grps <- sort(unique(group))
    gm <- matrix(NA_real_, length(grps), length(grps), dimnames = list(grps, grps))
    for (a in grps) for (b in grps) {
        sub <- m[group == a, group == b, drop = FALSE]
        if (a == b) sub <- sub[upper.tri(sub)]   # own group: each pair once, no self-comparisons
        if (length(sub) && any(!is.na(sub))) gm[a, b] <- median(sub, na.rm = TRUE)
    }
    write.table(data.frame(group = grps, signif(gm, 3), check.names = FALSE),
                paste0(out_prefix, ".group_discordance.tsv"),
                sep = "\t", quote = FALSE, row.names = FALSE, na = "NA")
    cat("\nMedian discordance between groups (diagonal = within group):\n")
    print(signif(gm, 3))

    cat("\nSample status:\n")
    print(table(summ$status))
    flagged <- summ[summ$status != "OK", ]
    if (nrow(flagged) > 0) {
        cat("\nSamples to check:\n")
        print(flagged[, c("sample", "group", "best_group", "median_frac_own_group",
                          "closest_other_group", "median_frac_closest_other", "nearest1", "frac1")],
              row.names = FALSE)
    }
    cat("\n10 samples least clearly matching their own group (highest own_to_other_ratio):\n")
    top <- summ[order(-replace(summ$own_to_other_ratio, is.na(summ$own_to_other_ratio), -Inf)), ]
    print(head(top[, c("sample", "group", "median_frac_own_group", "closest_other_group",
                       "median_frac_closest_other", "own_to_other_ratio")], 10), row.names = FALSE)
} else {
    cat("\n10 samples furthest from their nearest neighbour:\n")
    print(head(summ[, c("sample", "nearest1", "frac1", "nearest2", "frac2")], 10), row.names = FALSE)
}

########## Heatmap #################

# hierarchical clustering (average linkage) needs every pair; fill NA pairs with
# the largest discordance seen so they cluster away from everything (shown grey)
m_fill <- m
max_d <- max(m, na.rm = TRUE)
m_fill[is.na(m_fill)] <- max_d
hc <- hclust(as.dist(m_fill), method = "average")
dend <- as.dendrogram(hc)

heat_cols <- hcl.colors(100, "viridis")
side_cols <- NULL
grp_pal <- NULL
if (!is.null(group)) {
    grps <- sort(unique(group))
    grp_pal <- setNames(hcl.colors(max(length(grps), 2), "Dark 3")[seq_along(grps)], grps)
    if ("unassigned" %in% grps) grp_pal["unassigned"] <- "grey80"
    side_cols <- unname(grp_pal[group])
}

size_in <- max(8, 3 + n * 0.08)
lab_cex <- max(0.15, min(1, 25 / n))

draw_heat <- function(mat, zmax, title) {
    mat[mat > zmax] <- zmax
    args <- list(x = mat, Rowv = dend, Colv = dend, symm = TRUE, scale = "none",
                 col = heat_cols, zlim = c(0, zmax), na.rm = TRUE,
                 cexRow = lab_cex, cexCol = lab_cex, margins = c(8, 8), main = title)
    if (!is.null(side_cols)) {
        args$RowSideColors <- side_cols
        args$ColSideColors <- side_cols
    }
    par(bg = "white")
    do.call(heatmap, args)
}

pdf(paste0(out_prefix, ".heatmap.pdf"), width = size_in, height = size_in)
draw_heat(m, max_d, sprintf("Genotype discordance, full scale (0 - %.3f)", max_d))
draw_heat(m, min(LOW_CAP, max_d),
          sprintf("Genotype discordance, capped at %.3f (within-line structure)", min(LOW_CAP, max_d)))

# page 3: colour keys (base heatmap() has no legend)
par(mfrow = c(1, 1), mar = c(5, 4, 4, 2), bg = "white")
plot.new()
plot.window(xlim = c(0, 1), ylim = c(0, 1))
title("Colour keys")
key <- function(y, zmax, label) {
    xs <- seq(0.1, 0.9, length.out = length(heat_cols) + 1)
    rect(xs[-length(xs)], y, xs[-1], y + 0.06, col = heat_cols, border = NA)
    text(c(0.1, 0.5, 0.9), y - 0.03, sprintf("%.3f", c(0, zmax / 2, zmax)), cex = 0.9)
    text(0.5, y + 0.1, label, cex = 1)
}
key(0.8, max_d, "Page 1: fraction of differing genotypes")
key(0.55, min(LOW_CAP, max_d), sprintf("Page 2: capped at %.3f (higher values = brightest)", min(LOW_CAP, max_d)))
if (n_low > 0) text(0.5, 0.42, sprintf("%d pair(s) with < %g sites compared: drawn as gaps, clustered as max", n_low, min_sites), cex = 0.9)
if (!is.null(grp_pal)) {
    legend("bottom", legend = names(grp_pal), fill = grp_pal, title = "Group (side bars)",
           ncol = min(4, length(grp_pal)), bty = "n")
}
invisible(dev.off())

cat("\nWrote:", paste0(out_prefix, c(".discordance_matrix.tsv", ".sample_summary.tsv",
                                     if (!is.null(group)) ".group_discordance.tsv",
                                     ".heatmap.pdf")), sep = "\n  ")
