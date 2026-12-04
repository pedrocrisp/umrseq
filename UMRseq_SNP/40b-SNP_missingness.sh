#!/bin/bash -l
#SBATCH --job-name 40b-SNP_missingness
#SBATCH --requeue
#SBATCH --partition=general

########## UMR-seq SNP calling - QC: per-sample and per-site missingness #################
set -xeuo pipefail

echo ------------------------------------------------------
echo SBATCH: working directory is $SLURM_SUBMIT_DIR
echo SBATCH: job identifier is $SLURM_JOBID
echo ------------------------------------------------------

#cd into work dir
echo changing to SLURM_SUBMIT_DIR
cd "$SLURM_SUBMIT_DIR"
echo working dir is now $PWD

########## Modules #################

module load bcftools/1.22-gcc-14.2.0

########## Set up #################

mkdir -p $OUTPUT_DIR

VCF_FILE_LIST="${OUTPUT_DIR}/raw_vcf_list.txt"
SNPS_VCF="${OUTPUT_DIR}/raw_snps.q${MIN_QUAL}.vcf.gz"
SNPS_DP_VCF="${OUTPUT_DIR}/raw_snps.q${MIN_QUAL}.dp${MIN_DP}.vcf.gz"
SAMPLE_TABLE="${OUTPUT_DIR}/sample_missingness.q${MIN_QUAL}.dp${MIN_DP}.tsv"
SITE_TABLE="${OUTPUT_DIR}/site_missingness_thresholds.q${MIN_QUAL}.dp${MIN_DP}.tsv"

# missing data thresholds to report site counts for
THRESHOLDS="0.05 0.1 0.2 0.3 0.5 1"

# list every region's raw VCF, in regions list order (bcftools concat
# needs the regions in the same order as the VCF header contigs)
> "$VCF_FILE_LIST"
while IFS= read -r region; do
    [ -z "$region" ] && continue
    echo "${INPUT_DIR}/${region}.raw.vcf.gz" >> "$VCF_FILE_LIST"
done < "$REGIONS_LIST"

echo "Combining $(wc -l < "$VCF_FILE_LIST") region VCFs"

########## Run #################

echo "Combining regions, keeping biallelic SNPs with QUAL >= ${MIN_QUAL} at $(date)"
# -m2 -M2 -v snps   biallelic SNPs only (same as 41-SNP_filter)
bcftools concat -f "$VCF_FILE_LIST" -Ou | \
bcftools view -m2 -M2 -v snps -i "QUAL>=${MIN_QUAL}" -Oz -o "$SNPS_VCF"
bcftools index "$SNPS_VCF"

echo "Setting genotypes with FORMAT/DP < ${MIN_DP} to missing at $(date)"
# setGT: -t q  only change genotypes matching -i
#        -n .  set them to missing
bcftools +setGT "$SNPS_VCF" -Oz -o "$SNPS_DP_VCF" -- -t q -n . -i "FMT/DP<${MIN_DP}"
bcftools index "$SNPS_DP_VCF"

# per-sample missing genotype counts for one VCF: prints '<n_missing>\t<fraction>'
# per sample, in VCF sample order
sample_missing() {
    bcftools query -f '[%GT\t]\n' "$1" | \
    awk -F'\t' '{
        for (i = 1; i < NF; i++) if ($i == "./." || $i == ".") miss[i]++
        ncol = NF - 1; n++
    } END {
        for (i = 1; i <= ncol; i++) printf "%d\t%.4f\n", miss[i] + 0, (n > 0 ? (miss[i] + 0) / n : 0)
    }'
}

echo "Counting per-sample missingness at $(date)"
bcftools query -l "$SNPS_VCF" > "${OUTPUT_DIR}/vcf_samples.txt"
sample_missing "$SNPS_VCF" > "${OUTPUT_DIR}/tmp_missing_q.txt"
sample_missing "$SNPS_DP_VCF" > "${OUTPUT_DIR}/tmp_missing_dp.txt"

# sample table: worst (highest missingness after depth masking) first
{
    printf "sample\tn_missing_q%s\tfrac_missing_q%s\tn_missing_dp%s\tfrac_missing_dp%s\n" "$MIN_QUAL" "$MIN_QUAL" "$MIN_DP" "$MIN_DP"
    paste "${OUTPUT_DIR}/vcf_samples.txt" "${OUTPUT_DIR}/tmp_missing_q.txt" "${OUTPUT_DIR}/tmp_missing_dp.txt" | \
    sort -t$'\t' -k5,5gr
} > "$SAMPLE_TABLE"
rm -v "${OUTPUT_DIR}/tmp_missing_q.txt" "${OUTPUT_DIR}/tmp_missing_dp.txt"

echo "Counting sites passing missing data thresholds at $(date)"
{
    printf "max_missing\tsites_q%s\tsites_dp%s\n" "$MIN_QUAL" "$MIN_DP"
    for t in $THRESHOLDS; do
        n_q=$(bcftools view -H -e "F_MISSING > ${t}" "$SNPS_VCF" | wc -l)
        n_dp=$(bcftools view -H -e "F_MISSING > ${t}" "$SNPS_DP_VCF" | wc -l)
        printf "%s\t%s\t%s\n" "$t" "$n_q" "$n_dp"
    done
} > "$SITE_TABLE"

########## Check outputs #################

for f in "$SNPS_VCF" "$SNPS_DP_VCF" "$SAMPLE_TABLE" "$SITE_TABLE"; do
    if [ ! -s "$f" ]; then
        echo "ERROR: Output file was not created or is empty: $f"
        exit 1
    fi
done

echo "SNPs (QUAL >= ${MIN_QUAL}): $(bcftools index -n "$SNPS_VCF")"
echo ""
echo "Sites passing each missing data threshold (max_missing = 1 is all sites):"
column -t "$SITE_TABLE"
echo ""
echo "20 samples with the most missing data (after depth masking):"
head -21 "$SAMPLE_TABLE" | column -t

echo "Completed missingness QC at $(date)"
