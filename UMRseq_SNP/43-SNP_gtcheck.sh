#!/bin/bash -l
#SBATCH --job-name 43-SNP_gtcheck
#SBATCH --requeue
#SBATCH --partition=general

########## UMR-seq SNP calling - pairwise sample genotype comparison (gtcheck) #################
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

mkdir -p $OUTPUT_DIR

GTCHECK_RAW="${OUTPUT_DIR}/${OUT_PREFIX}.gtcheck.txt"
PAIRS="${OUTPUT_DIR}/${OUT_PREFIX}.gtcheck_pairs.tsv"

echo "Input VCF: $INPUT_VCF"
echo "Sample groups: $SAMPLE_GROUPS"
echo "Min sites per pair: $MIN_SITES"

########## Run gtcheck #################

module load bcftools/1.22-gcc-14.2.0

echo "Samples: $(bcftools query -l "$INPUT_VCF" | wc -l)"
echo "Sites: $(bcftools index -n "$INPUT_VCF" 2>/dev/null || bcftools view -H "$INPUT_VCF" | wc -l)"

echo "Running bcftools gtcheck at $(date)"
# only one VCF given (no -g), so every sample is compared with every other sample
# -u GT  compare called genotypes (not genotype likelihoods)
# -e 0   report discordance as the plain number of differing genotypes
bcftools gtcheck -u GT -e 0 "$INPUT_VCF" > "$GTCHECK_RAW"

# record gtcheck's description of its output columns in the log
grep '^#' "$GTCHECK_RAW" || true

# pull out the DCv2 (pairwise discordance) lines. Columns are found by name from
# gtcheck's '#DCv2' header line, so a change in column order between bcftools
# versions is caught rather than silently misread
echo "Extracting pairwise counts at $(date)"
awk -F'\t' '
    /^#DCv2/ {
        for (i = 2; i <= NF; i++) {
            h = tolower($i)
            if (h ~ /query/)                 q = i
            else if (h ~ /genotyped/)        g = i
            else if (h ~ /discordance/)      d = i
            else if (h ~ /sites compared/)   s = i
        }
        if (!q || !g || !d || !s) {
            print "ERROR: could not find query/genotyped/discordance/sites columns in: " $0 > "/dev/stderr"
            exit 1
        }
        print "sample1\tsample2\tn_diff\tn_sites"
        next
    }
    /^DCv2/ {
        if (!q) { print "ERROR: DCv2 line before #DCv2 header" > "/dev/stderr"; exit 1 }
        print $q "\t" $g "\t" $d "\t" $s
    }
' "$GTCHECK_RAW" > "$PAIRS"

n_pairs=$(($(wc -l < "$PAIRS") - 1))
echo "Sample pairs compared: $n_pairs"
if [ "$n_pairs" -lt 1 ]; then
    echo "ERROR: no DCv2 lines found in $GTCHECK_RAW"
    exit 1
fi

########## Matrix, heatmap and summary #################

# unload bcftools before loading R in case their toolchains clash
module unload bcftools/1.22-gcc-14.2.0
module load r/4.4.2-gfbf-2024a

echo "Building discordance matrix and heatmap at $(date)"
Rscript ${SCRIPT_DIR}/43-SNP_gtcheck_heatmap.R \
    "$PAIRS" \
    "$SAMPLE_GROUPS" \
    "$MIN_SITES" \
    "${OUTPUT_DIR}/${OUT_PREFIX}"

########## Check outputs #################

for f in "$GTCHECK_RAW" "$PAIRS" \
         "${OUTPUT_DIR}/${OUT_PREFIX}.discordance_matrix.tsv" \
         "${OUTPUT_DIR}/${OUT_PREFIX}.sample_summary.tsv" \
         "${OUTPUT_DIR}/${OUT_PREFIX}.heatmap.pdf"; do
    if [ ! -s "$f" ]; then
        echo "ERROR: Output file was not created or is empty: $f"
        exit 1
    fi
    echo "SUCCESS: $f"
done

echo "Completed gtcheck at $(date)"
