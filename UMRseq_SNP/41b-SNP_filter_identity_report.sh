#!/bin/bash -l
#SBATCH --job-name 41b-SNP_filter_identity_report
#SBATCH --requeue
#SBATCH --partition=general

########## UMR-seq SNP calling - Step 2 (alternative): per-sample missing data report #################
# Submitted by 41b-SNP_filter_identity_sbatch.sh to run after every array task
# has finished. Combines each region's '<region>.sample_missing.tsv' into one
# per-sample table of missing genotypes in the filtered SNPs.
set -xeuo pipefail

echo ------------------------------------------------------
echo SBATCH: working directory is $SLURM_SUBMIT_DIR
echo SBATCH: job identifier is $SLURM_JOBID
echo ------------------------------------------------------

#cd into work dir
echo changing to SLURM_SUBMIT_DIR
cd "$SLURM_SUBMIT_DIR"
echo working dir is now $PWD

########## Set up #################

REPORT="${OUTPUT_DIR}/sample_missingness_filtered.tsv"
FILE_LIST="${OUTPUT_DIR}/sample_missing_file_list.txt"

# list every region's per-sample file, failing if any is absent
> "$FILE_LIST"
missing=0
while IFS= read -r region; do
    [ -z "$region" ] && continue
    f="${OUTPUT_DIR}/${region}.sample_missing.tsv"
    if [ ! -s "$f" ]; then
        echo "ERROR: Per-sample missing data file not found or empty: $f"
        missing=$((missing + 1))
    fi
    echo "$f" >> "$FILE_LIST"
done < "$REGIONS_LIST"
if [ "$missing" -gt 0 ]; then
    echo "ERROR: $missing region file(s) missing"
    exit 1
fi

########## Run #################

echo "Combining $(wc -l < "$FILE_LIST") region files at $(date)"

# sum sites and missing genotypes per sample across regions; worst sample first
# (every region lists the same samples, so each sample's n_sites is the total sites)
{
    printf "sample\tn_sites\tn_missing\tfrac_missing\n"
    xargs cat < "$FILE_LIST" | \
    awk -F'\t' '{
        sites[$1] += $2; miss[$1] += $3
    } END {
        for (s in sites) printf "%s\t%d\t%d\t%.4f\n", s, sites[s], miss[s], (sites[s] > 0 ? miss[s] / sites[s] : 0)
    }' | \
    sort -t$'\t' -k4,4gr
} > "$REPORT"
rm -v "$FILE_LIST"

########## Check outputs #################

if [ ! -s "$REPORT" ]; then
    echo "ERROR: Report was not created or is empty: $REPORT"
    exit 1
fi

echo "Samples: $(($(wc -l < "$REPORT") - 1))"
echo "Filtered sites: $(awk -F'\t' 'NR==2{print $2}' "$REPORT")"
echo ""
echo "Median fraction missing: $(awk -F'\t' 'NR>1{print $4}' "$REPORT" | sort -g | awk '{a[NR]=$1} END{print a[int((NR+1)/2)]}')"
echo ""
echo "20 samples with the most missing data in the filtered SNPs:"
head -21 "$REPORT" | column -t

echo "Completed per-sample missing data report at $(date)"
