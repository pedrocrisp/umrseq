# UMR-seq SNP Calling Module

Disclaimer: these pipeline scripts are still in development, provided for use
without warranty.

Version dev v2.0
UMR-seq pipeline dev team

# Acknowledgements

The original SNP calling scripts (`7.call_snps`: `1.call.array.files.slm`,
`2.filter.slm`, `3.merge.sh`, `remove_hets.py`) were developed by Agnieszka
A. Golicz <agnieszka.golicz@agrar.uni-giessen.de>. They have been reformatted
into the same pipeline format as the other UMR-seq modules, so they can be run
on any dataset, but full credit goes to the original developer.

# Overview

Calls SNPs jointly across a cohort of UMR-seq samples from the aligned BAM
files, for example to compare genetic and epigenetic (UMR) variation in the
same samples. Starts after `02b-filter-dups` from the UMRseq pipeline
(`../UMRseq/README_UMRSEQ.md`), using the de-duplicated BAMs.

Three steps, run one after the other:

1. **Per-region SNP calling** - array job, one task per reference sequence.
   Each task runs `bcftools mpileup` + `bcftools call` across **every**
   sample's BAM at once (joint calling), for one region.
2. **Per-region filtering** - array job, one task per region. Keeps
   biallelic SNPs passing missing data and minor allele frequency thresholds.
   Separate from step 1 so you can re-filter with different thresholds
   without repeating the slow calling step.
3. **Merge and het filter** - single job. Concatenates every region into one
   VCF, then removes sites with too many heterozygous calls.

Script trios, run in order:

- `40-SNP_call_sbatch.sh` -> `40-SNP_call.sh` (array job, step 1)
- `40b-SNP_missingness_sbatch.sh` -> `40b-SNP_missingness.sh` (single job, optional QC between steps 1 and 2)
- `41-SNP_filter_sbatch.sh` -> `41-SNP_filter.sh` (array job, step 2)
- `41b-SNP_filter_identity_sbatch.sh` -> `41b-SNP_filter_identity.sh` (array job, alternative step 2 with depth masking), then `41b-SNP_filter_identity_report.sh` (single job, per-sample missing data report; submitted automatically)
- `42-SNP_merge_sbatch.sh` -> `42-SNP_merge.sh` -> `42-SNP_remove_hets.py` (single job, step 3)
- `43-SNP_gtcheck_sbatch.sh` -> `43-SNP_gtcheck.sh` -> `43-SNP_gtcheck_heatmap.R` (single job, optional sample identity check after step 3)

Each `_sbatch.sh` script checks its inputs, creates a timestamped log folder
(`logs/<YYYYMMDD-HHMMSS>_<step>/`) with a copy of the scripts and input lists,
and submits the job. Run with no arguments to print its usage. All paths are
relative to the directory you submit from (normally the project root, so
UMRseq BAMs are under `analysis/`).

To convert UMR presence/absence calls into the same VCF format, for joint
analysis with these SNPs, see `43-UMR_calls_to_vcf` in
`../consensus_UMR/README_UMR_CONSENSUS.md`.

## Dependencies

- bcftools 1.22, loaded in each job script with
  `module load bcftools/1.22-gcc-14.2.0` (edit the `module load` line if the
  module version changes) - no conda environment needed
- `python3` for step 3 (3.6+, standard library only - whichever `python3` is
  on your `PATH`, e.g. the system `/usr/bin/python3` or your own conda's)
- R for `43-SNP_gtcheck`, loaded with `module load r/4.4.2-gfbf-2024a`
  (base R only, no packages to install)
- The reference fasta used for `02-bowtie2`, with a `.fai` index
  (`samtools faidx genome.fa`).
- Indexed BAMs (`.bai` or `.csi`) - `02b-filter-dups` writes `.bai` indexes.

# Usage

## Inputs

- `samples.txt` - one sample prefix per line, same as the UMRseq pipeline.
  These become the sample names in the VCF.
- `regions.txt` - one reference sequence name per line; each becomes one
  array task in steps 1 and 2. To call every sequence in the reference:

  ```bash
  cut -f1 genome.fa.fai > regions.txt
  ```

  For references with many small scaffolds, list only the chromosomes (each
  line is a separate job). Split-chromosome references (e.g. wheat
  `chr1A_part1`, `chr1A_part2`) work as-is, one task per part.

## Step 1: per-region SNP calling (array job)

```bash
bash 40-SNP_call_sbatch.sh \
    samples.txt \
    _sorted_NoDup_ProPairs.bam \
    analysis/trimmed_align_bowtie2_filtered \
    ~/refseqs/wheat/genome.fa \
    regions.txt \
    ./snps_raw \
    24:00:00 \
    20 \
    AccountString
```

Arguments: `<sample_list> <bam_suffix> <bam_dir> <reference_fasta>
<regions_list> <output_dir> <walltime> <memory> <account>`.

BAMs are matched as `<bam_dir>/<sample_prefix>*<bam_suffix>`. Before
submitting, the runner checks that every sample matches exactly one BAM with
an index, then writes `bam_list.txt` and `sample_names.txt` (same order) to
`output_dir`, so a missing BAM fails straight away rather than in every task.

Calling settings (fixed in `40-SNP_call.sh`, same as the original):

- `bcftools mpileup --skip-indels --min-MQ 10 -a FORMAT/AD,FORMAT/DP` - SNPs
  only, MAPQ >= 10 (matches the `02-bowtie2` filter), and per-sample allele
  depth (AD) and read depth (DP) recorded for downstream depth filtering
- `bcftools call --ploidy 2 -mv` - diploid multiallelic caller, variant sites
  only. For polyploids where subgenomes are separate chromosomes (e.g. wheat)
  each subgenome is called as diploid

The UMRseq BAMs have no read groups, so mpileup would name each sample by its
BAM path - the VCF is renamed to the sample prefixes with `bcftools reheader`.

Walltime depends on region size and number of samples; joint calling a large
chromosome across hundreds of samples can take many hours - test with a few
regions first.

Wait for every array task to finish successfully (`squeue --me`), then:

## Optional: check missingness before filtering (single job)

```bash
bash 40b-SNP_missingness_sbatch.sh \
    regions.txt \
    ./snps_raw \
    ./snps_missingness \
    30 \
    5 \
    4:00:00 \
    16 \
    AccountString
```

Arguments: `<regions_list> <input_dir> <output_dir> <min_qual> <min_dp>
<walltime> <memory> <account>`.

Combines every region's raw VCF from step 1 into one VCF of biallelic SNPs
with `QUAL >= min_qual`, then makes a depth-masked copy where genotypes with
`FORMAT/DP < min_dp` are set to missing (`bcftools +setGT`). For both
versions it reports:

- **per-sample missingness** - fraction of sites with no genotype call in
  each sample. Samples far above the rest are usually low-coverage libraries;
  consider removing them before filtering sites. With UMR-seq, missingness
  can also differ between tissues or developmental stages, because coverage
  follows unmethylated regions
- **sites passing each missing data threshold** (`0.05` to `0.5`, plus all
  sites) - use this to choose `max_missing` for step 2

Outputs in `output_dir`:

- `raw_snps.q<min_qual>.vcf.gz` (+ `.csi`) - all regions, biallelic SNPs, QUAL filtered
- `raw_snps.q<min_qual>.dp<min_dp>.vcf.gz` (+ `.csi`) - the same with low-depth genotypes set to missing
- `sample_missingness.q<min_qual>.dp<min_dp>.tsv` - per sample: missing count
  and fraction before and after depth masking, worst first
- `site_missingness_thresholds.q<min_qual>.dp<min_dp>.tsv` - sites kept at
  each `max_missing` threshold, before and after depth masking
- `raw_vcf_list.txt`, `vcf_samples.txt` - region VCFs combined, and sample order

Both tables and the 20 worst samples are also printed to the job stdout log.
Re-run with different `min_qual`/`min_dp` into the same `output_dir` - the
file names include both values, so runs don't overwrite each other. Joint
VCFs for large cohorts can be big; delete the two VCFs once you have chosen
your thresholds if space is tight.

## Step 2: per-region filtering (array job)

```bash
bash 41-SNP_filter_sbatch.sh \
    regions.txt \
    ./snps_raw \
    ./snps_filtered \
    0.1 \
    0.05 \
    2:00:00 \
    8 \
    AccountString
```

Arguments: `<regions_list> <input_dir> <output_dir> <max_missing> <min_maf>
<walltime> <memory> <account>`.

- `max_missing` - remove sites where more than this fraction of samples have
  a missing genotype (`0.1` = keep sites called in at least 90% of samples)
- `min_maf` - minimum minor allele frequency (`0.05`)

`0.1` and `0.05` are the original pipeline's values; adjust for your dataset
(e.g. relax `max_missing` for low-coverage samples, or raise `min_maf` for a
small cohort). Also keeps biallelic SNPs only (`-m2 -M2 -v snps`).

To compare thresholds, re-run with a different `output_dir` - step 1 doesn't
need repeating.

## Step 2 (alternative): filtering with depth masking (array job)

Use instead of `41-SNP_filter` when low-depth genotype calls are a concern,
or when a real variant may be carried by only a small group of samples - for
example checking that inbred lines and seed lots match their labels and
looking for introgressions, where a minor allele frequency filter would
remove variants private to one seed lot.

```bash
bash 41b-SNP_filter_identity_sbatch.sh \
    regions.txt \
    ./snps_raw \
    ./snps_filtered_identity \
    30 \
    5 \
    0.1 \
    3 \
    none \
    2:00:00 \
    8 \
    AccountString
```

Arguments: `<regions_list> <input_dir> <output_dir> <min_qual> <min_dp>
<max_missing> <min_mac> <exclude_samples|none> <walltime> <memory> <account>`.

Filters applied, in order:

1. remove the samples listed in `exclude_samples` (one name per line, e.g.
   poor samples found with `40b-SNP_missingness`), or `none` to keep all
2. biallelic SNPs with `QUAL >= min_qual`
3. set genotypes with `FORMAT/DP < min_dp` to missing
4. remove sites where more than `max_missing` of samples are missing,
   counted after step 3
5. minor allele count `>= min_mac`, counted in allele copies (a homozygous
   sample counts 2, a het 1). `3` means the minor allele is seen in at
   least 2 samples, which removes single-sample errors but keeps variants
   shared by a group of samples. `0` turns it off

Use `40b-SNP_missingness` first to choose `min_dp`, `max_missing` and which
samples to exclude. Outputs have the same names as step 2
(`<region>.filtered.vcf.gz` + `.csi`), so pass this `output_dir` to step 3 as
its `input_dir`. The number of samples, and sites before and after
filtering, are printed to each task's stdout log.

The wrapper also submits a report job that starts once every array task has
succeeded (if any task fails, it is cancelled). It writes
`sample_missingness_filtered.tsv`: for each sample, its number of missing
genotypes among the filtered SNPs, worst sample first. Its stdout log shows
the median and the 20 worst samples. This measures missing data on the sites
used downstream, unlike the 40b table, which counts every raw site. Samples
far above the median (e.g. missing more than 30-50% of filtered sites) are
candidates for `exclude_samples`. Removing them lets more sites pass
`max_missing`, so re-run 41b after updating the list.

## Step 3: merge regions and remove het sites (single job)

```bash
bash 42-SNP_merge_sbatch.sh \
    regions.txt \
    ./snps_filtered \
    ./snps_merged \
    all_samples \
    0.1 \
    0.05 \
    0.05 \
    4:00:00 \
    8 \
    AccountString
```

Arguments: `<regions_list> <input_dir> <output_dir> <out_prefix>
<max_het_frac> <min_hom_alt_frac> <min_hom_ref_frac> <walltime> <memory>
<account> [hom_gt_het]`.

Concatenates every region's filtered VCF in `regions.txt` order, then runs
`42-SNP_remove_hets.py`, which keeps only sites where:

1. homozygous-alt (`1/1`) calls outnumber heterozygous (`0/1`) calls
   (unless `hom_gt_het` is `no`),
2. het calls are below `max_het_frac` of samples (suggested `0.1`),
3. hom-alt calls are above `min_hom_alt_frac` of samples (suggested `0.05`), and
4. hom-ref (`0/0`) calls are above `min_hom_ref_frac` of samples (suggested `0.05`).

Fractions are of all samples, including missing genotypes. This is aimed at
mostly-homozygous (inbred) material, where het calls at a site usually mean
mis-mapping between paralogues or subgenomes rather than true
heterozygosity. The suggested thresholds are the original `remove_hets.py`
values; adjust them for your material (e.g. raise `max_het_frac` for
outcrossing species).

The thresholds are strictly "above"/"below", so a `min_hom_alt_frac` or
`min_hom_ref_frac` of `0` still requires at least one such call; pass a
negative value (e.g. `-1`) to turn that check off.

### Checking line identity and introgressions

`hom_gt_het` is an optional last argument: `yes` (the default, the original
behaviour) or `no`. Rule 1 and `min_hom_alt_frac` remove sites where a group
of samples is het and everyone else is hom-ref - exactly the pattern of an
outcrossed seed lot or a still-segregating introgression. When checking that
inbred lines and seed lots match their labels, turn both off and rely on
`max_het_frac` to remove paralogue artefacts (het across many samples of
every line):

```bash
bash 42-SNP_merge_sbatch.sh \
    regions.txt \
    ./snps_filtered_identity \
    ./snps_merged_identity \
    all_samples \
    0.2 \
    -1 \
    0 \
    4:00:00 \
    8 \
    AccountString \
    no
```

Set `max_het_frac` above the fraction of samples in your smallest group of
interest (e.g. one seed lot), so a fully het lot survives, but below the het
fraction of paralogue sites. Use with step 2's output from
`41b-SNP_filter_identity` (whose minor allele count filter replaces the
`min_hom_alt_frac`/`min_hom_ref_frac` checks for removing near-monomorphic
sites).

## Optional: check sample identity with gtcheck (single job)

Compares every pair of samples with `bcftools gtcheck`. For each pair it
counts the genotypes that differ, at sites where both samples are called,
and divides by the sites compared to get a **discordance** (fraction of
differing genotypes). Samples of the same inbred line should be near 0
(genotyping error only); different lines are far apart. Because each pair is
compared only where both are called, samples with a lot of missing data are
still comparable, just on fewer sites.

```bash
bash 43-SNP_gtcheck_sbatch.sh \
    ./snps_merged_identity/all_samples.snps.nohet.vcf.gz \
    ./snps_gtcheck \
    all_samples \
    sample_groups.tsv \
    1000 \
    2:00:00 \
    8 \
    AccountString
```

Arguments: `<input.vcf.gz> <output_dir> <out_prefix> <sample_groups.tsv|none>
<min_sites> <walltime> <memory> <account>`.

- `sample_groups.tsv` - tab-separated, with a header line and columns
  `sample` and `group` (e.g. the line each sample is labelled as). Other
  columns are ignored, and samples missing from the file are reported as
  `unassigned`. Use `none` to skip the group checks:

  ```
  sample	group
  So_3a	Line1
  So_4a	Line1
  OS0694-005_Leaf	Line2
  ```

- `min_sites` - pairs compared at fewer sites than this are treated as
  unknown (e.g. `1000`).

`43-SNP_gtcheck_heatmap.R` then writes the discordance matrix, a clustered
heatmap and a per-sample summary. With a groups file, each sample gets a
`status`:

- `OK` - closest to its own group
- `CHECK_closer_to_<group>` - closer to another group than its own: a
  possible sample swap or mislabelled seed lot
- `CHECK_intermediate_with_<group>` - closest to its own group, but its
  discordance to its own group is more than 0.2 of that to the closest other
  group (`own_to_other_ratio`; correct samples are near 0): a possible
  mixture, outcross or contaminated sample
- `NO_GROUP_MATES`, `TOO_FEW_SITES`, `UNASSIGNED` - could not be checked

Problem samples are listed first in the summary and printed to the job
stdout log, with the group x group median discordance. The heatmap PDF has
the full scale on page 1 (lines should form clear blocks, and a swapped
sample sits in another line's block), and a scale capped at 0.05 on page 2
to show structure within lines (seed lots, partial introgressions). Page 3
has the colour keys. The 0.2 ratio and 0.05 cap are set at the top of the R
script.

gtcheck gives one genome-wide number per pair, so a small introgression only
raises a sample's discordance to its own line slightly. Use page 2 and
`own_to_other_ratio` to spot candidates, then check them along the
chromosomes.

# Outputs

**Step 1** (in step 1's `output_dir`):

- `bam_list.txt`, `sample_names.txt` - BAMs used and their VCF sample names
- `<region>.raw.vcf.gz` (+ `.csi`) - all variant sites called in that region

**Step 2** (in step 2's `output_dir`): `<region>.filtered.vcf.gz` (+ `.csi`)
- biallelic SNPs passing the missing data and MAF filters. Site counts before
and after filtering are printed to the job stdout log.

**Step 2 alternative, 41b** (in its `output_dir`): `<region>.filtered.vcf.gz`
(+ `.csi`) as above, plus:

- `<region>.sample_missing.tsv` - per-sample sites and missing genotypes in
  that region (no header; input to the report)
- `sample_missingness_filtered.tsv` - `sample`, `n_sites`, `n_missing`,
  `frac_missing` across all regions, worst sample first

**Step 3** (in step 3's `output_dir`):

- `<out_prefix>.snps.vcf.gz` (+ `.csi`) - all regions' filtered SNPs combined
- `<out_prefix>.snps.nohet.vcf.gz` (+ `.csi`) - after the het filter; this is
  the final SNP set
- `<out_prefix>.filtered_vcf_list.txt` - the region VCFs merged, in order

SNP counts for both VCFs are printed to the job stdout log, and the het
filter's kept/removed counts to the stderr log.

**gtcheck, 43** (in its `output_dir`):

- `<out_prefix>.gtcheck.txt` - raw `bcftools gtcheck` output
- `<out_prefix>.gtcheck_pairs.tsv` - `sample1`, `sample2`, `n_diff`,
  `n_sites` for every pair
- `<out_prefix>.discordance_matrix.tsv` - sample x sample fraction of
  differing genotypes (`NA` = fewer than `min_sites` compared)
- `<out_prefix>.sample_summary.tsv` - per sample: 3 nearest samples and, with
  groups, median discordance to its own and the closest other group,
  `own_to_other_ratio`, `best_group` and `status`; problem samples first
- `<out_prefix>.group_discordance.tsv` - group x group median discordance
  (with groups only)
- `<out_prefix>.heatmap.pdf` - clustered heatmaps (full and capped scale) and
  colour keys

# Changes from the original scripts

- Inputs (BAMs, reference, regions, sample names) are arguments instead of
  hard-coded paths and dataset-specific list files.
- Regions are passed to mpileup with `-r <sequence>`, so the per-region BED
  files (`make_bed.py`, `Wheat.chrs`) are no longer needed.
- Sample names are set with `bcftools reheader` from `samples.txt`, instead
  of stripping BAM paths and suffixes with `sed`.
- mpileup also records `FORMAT/AD,FORMAT/DP` (new - the calls themselves are
  unchanged).
- The missing data and MAF thresholds are arguments to step 2.
- Regions are merged in `regions.txt` order (the original used `ls` order,
  which can differ from the reference sequence order that `bcftools concat`
  expects).
- All outputs are bgzipped and indexed.
