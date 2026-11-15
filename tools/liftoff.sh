#!/bin/bash -l
#SBATCH --job-name liftoff
#SBATCH --requeue
#SBATCH --partition=general

########## Liftoff: lift a GFF annotation from a reference to a target assembly #################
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
module load miniconda3/23.9.0-0
source $EBROOTMINICONDA3/etc/profile.d/conda.sh

# env needs liftoff, minimap2 and samtools, eg:
# conda create -n liftover -c conda-forge -c bioconda liftoff minimap2 samtools -y
# clear any conda env inherited from the submitting shell, otherwise 'conda activate'
# swaps the env into that env's PATH slot, behind the module's bin/ added by 'module load'
while [ "${CONDA_SHLVL:-0}" -gt 0 ]; do conda deactivate; done
conda activate $conda_enviro

liftoff --version
minimap2 --version
samtools --version | head -1

########## Set up #################

out_gff="${OUTPUT_DIR}/${OUTPUT_PREFIX}.gff3"
unmapped="${OUTPUT_DIR}/${OUTPUT_PREFIX}_unmapped_features.txt"
# minimap2 alignments and other intermediate files
intermediate_dir="${OUTPUT_DIR}/${OUTPUT_PREFIX}_intermediate_files"

echo "Reference annotation: $REF_GFF"
echo "Reference assembly:   $REF_FA"
echo "Target assembly:      $TARGET_FA"

########## Run #################

# -g       reference annotation
# -o       lifted annotation
# -u       features that could not be lifted
# -dir     where the minimap2 alignments go
# -p       threads
# -polish  re-align to fix start/stop codons and frame shifts; writes an extra ${out_gff}_polished
# -copies  also look for extra gene copies in the target (copies must have >= -sc identity, default 1.0)
# positional args: target first, then reference
echo "Starting liftoff at $(date)"

liftoff \
    -g "$REF_GFF" \
    -o "$out_gff" \
    -u "$unmapped" \
    -dir "$intermediate_dir" \
    -p "$THREADS" \
    -polish \
    -copies \
    "$TARGET_FA" \
    "$REF_FA"

########## Summary #################

for f in "$out_gff" "${out_gff}_polished"; do
    if [ -f "$f" ]; then
        echo "Genes in $f: $(awk -F'\t' '$3=="gene"' "$f" | wc -l)"
    else
        echo "ERROR: expected output not found: $f"
        exit 1
    fi
done

echo "Unmapped features: $(wc -l < "$unmapped")"

echo "Completed liftoff at $(date)"
