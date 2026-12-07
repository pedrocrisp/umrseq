#!/bin/bash -l
#SBATCH --job-name 41b-SNP_filter_identity
#SBATCH --requeue
#SBATCH --partition=general

########## UMR-seq SNP calling - Step 2 (alternative): per-region SNP filtering with depth masking #################
set -xeuo pipefail

echo ------------------------------------------------------
echo SBATCH: working directory is $SLURM_SUBMIT_DIR
echo SBATCH: job identifier is $SLURM_JOBID
echo SBATCH: array_ID is ${SLURM_ARRAY_TASK_ID}
echo ------------------------------------------------------

echo working dir is $PWD

#cd into work dir
echo changing to SLURM_SUBMIT_DIR
cd "$SLURM_SUBMIT_DIR"
echo working dir is now $PWD

########## Modules #################

module load bcftools/1.22-gcc-14.2.0

########## Set up region #################

#get region from list
#use sed, -n suppression pattern space, then 'p' to print item number {SLURM_ARRAY_TASK_ID}
REGION="$(/bin/sed -n ${SLURM_ARRAY_TASK_ID}p ${REGIONS_LIST})"

echo "Processing region: $REGION"

mkdir -p $OUTPUT_DIR

INPUT_VCF="${INPUT_DIR}/${REGION}.raw.vcf.gz"
OUTPUT_VCF="${OUTPUT_DIR}/${REGION}.filtered.vcf.gz"
# per-sample missing genotype counts in the filtered VCF, combined across
# regions by 41b-SNP_filter_identity_report.sh
SAMPLE_MISSING="${OUTPUT_DIR}/${REGION}.sample_missing.tsv"

echo "Input file: $INPUT_VCF"
echo "Output file: $OUTPUT_VCF"
echo "Min QUAL: $MIN_QUAL"
echo "Min genotype depth: $MIN_DP"
echo "Max missing: $MAX_MISSING"
echo "Min minor allele count: $MIN_MAC"
echo "Exclude samples: $EXCLUDE_SAMPLES"

if [ ! -f "$INPUT_VCF" ]; then
    echo "ERROR: Input VCF not found: $INPUT_VCF"
    exit 1
fi

# optional sample removal
# -S ^file          drop the samples listed in file
# --force-samples   don't fail if a listed sample isn't in the VCF
if [ "$EXCLUDE_SAMPLES" == "none" ]; then
    SAMPLE_OPTS=()
else
    SAMPLE_OPTS=(-S "^${EXCLUDE_SAMPLES}" --force-samples)
fi

########## Run #################

echo "Starting SNP filtering for $REGION at $(date)"

# 1. view      drop excluded samples; keep biallelic SNPs (-m2 -M2 -v snps) with QUAL >= MIN_QUAL
# 2. +setGT    set genotypes with FORMAT/DP < MIN_DP to missing (-t q: only genotypes matching -i; -n .: missing)
# 3. +fill-tags recalculate INFO/AC and AN from the masked genotypes (setGT doesn't update them,
#              and the minor allele count filter below uses them)
# 4. filter    exclude sites where more than MAX_MISSING of samples are missing (after masking)
# 5. view      minor allele count >= MIN_MAC (-c N:minor)
# '-' = read from the previous command in the pipe
# ${SAMPLE_OPTS[@]+...} expands to nothing when the array is empty (needed with set -u on older bash)
bcftools view ${SAMPLE_OPTS[@]+"${SAMPLE_OPTS[@]}"} -m2 -M2 -v snps -i "QUAL>=${MIN_QUAL}" -Ou "$INPUT_VCF" | \
bcftools +setGT -Ou - -- -t q -n . -i "FMT/DP<${MIN_DP}" | \
bcftools +fill-tags -Ou - -- -t AN,AC | \
bcftools filter -e "F_MISSING > ${MAX_MISSING}" -Ou - | \
bcftools view -c ${MIN_MAC}:minor -Oz -o "$OUTPUT_VCF" -
bcftools index "$OUTPUT_VCF"

echo "Counting per-sample missing genotypes in the filtered VCF at $(date)"
# one line per sample: '<sample>\t<n_sites>\t<n_missing>'
# query prints one line per site with a trailing tab after each genotype;
# n_samples comes from the header so a region with no sites still lists every sample
n_samples=$(bcftools query -l "$OUTPUT_VCF" | wc -l)
bcftools query -f '[%GT\t]\n' "$OUTPUT_VCF" | \
awk -F'\t' -v ns="$n_samples" '{
    for (i = 1; i <= ns; i++) if ($i == "./." || $i == ".") miss[i]++
    n++
} END {
    for (i = 1; i <= ns; i++) printf "%d\t%d\n", n + 0, miss[i] + 0
}' | \
paste <(bcftools query -l "$OUTPUT_VCF") - > "$SAMPLE_MISSING"

########## Check outputs #################

if [ ! -s "$SAMPLE_MISSING" ]; then
    echo "ERROR: Per-sample missing data file was not created or is empty: $SAMPLE_MISSING"
    exit 1
fi

if [ -f "$OUTPUT_VCF" ]; then
    echo "SUCCESS: Output file created: $OUTPUT_VCF"
    echo "Samples in output: $(bcftools query -l "$OUTPUT_VCF" | wc -l)"
    echo "Sites before filtering: $(bcftools index -n "$INPUT_VCF")"
    echo "Sites after filtering: $(bcftools index -n "$OUTPUT_VCF")"
else
    echo "ERROR: Output file was not created: $OUTPUT_VCF"
    exit 1
fi

echo "Completed SNP filtering for $REGION at $(date)"
