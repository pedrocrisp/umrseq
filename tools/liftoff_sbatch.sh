#!/bin/bash
#set -xe
set -xeuo pipefail

usage="USAGE:
bash liftoff_sbatch.sh <reference.gff> <reference_assembly.fa> <target_assembly.fa> <output_dir> <output_prefix> <threads> <walltime> <memory> <conda_enviro> <account_department>

Example:
bash liftoff_sbatch.sh ref.gff3 ref.fa target.fa liftoff_out target_lifted 8 24:00:00 64 liftover my_department

Arguments:
  reference.gff         - Annotation (GFF3/GTF) for the reference assembly
  reference_assembly.fa - Reference genome FASTA (the genome the annotation belongs to)
  target_assembly.fa    - Target genome FASTA (the genome to lift the annotation onto)
  output_dir            - Directory for outputs (created if it does not exist)
  output_prefix         - Prefix for output files, e.g. target_lifted
  threads               - CPUs for the job (passed to liftoff -p)
  walltime              - Job walltime (HH:MM:SS format)
  memory                - Memory in GB
  conda_enviro          - Conda environment with liftoff, minimap2 and samtools
  account_department    - SLURM account/department name"

#define step in the pipeline - should be the same name as the script
step=liftoff

######### Setup ################
if [ "$#" -lt "10" ]
then
echo "$usage"
exit -1
fi

#find script to run, makes it file system agnostic
if
[[ $OSTYPE == darwin* ]]
then
readlink=$(which greadlink)
else
readlink=readlink
fi
scriptdir="$(dirname $($readlink -f $0))"

# convert input paths to absolute paths so the job finds them regardless of where it runs
ref_gff=$($readlink -f "$1")
ref_fa=$($readlink -f "$2")
target_fa=$($readlink -f "$3")
output_dir=$4
output_prefix=$5
threads=$6
walltime=$7
mem=$8
conda_enviro=$9
account_department=${10}

#check that inputs exist
for f in "$ref_gff" "$ref_fa" "$target_fa"; do
    if [ ! -f "$f" ]; then
        echo "ERROR: Input file not found: $f"
        exit -1
    fi
done

echo "Reference annotation: $ref_gff"
echo "Reference assembly:   $ref_fa"
echo "Target assembly:      $target_fa"
echo "Output:               ${output_dir}/${output_prefix}.gff3"

########## Run #################

#make logs folder if it doesnt exist yet
mkdir -p logs

timestamp=$(date +%Y%m%d-%H%M%S)

#make output dir if it doesnt exist yet
mkdir -p "$output_dir"
output_dir=$($readlink -f "$output_dir")

#make logs folder, timestamped
log_folder=logs/${timestamp}_${step}
mkdir $log_folder

#script path and cat a record of what was run
script_to_sbatch=${scriptdir}/${step}.sh
cat $script_to_sbatch > ${log_folder}/script.log
cat $0 > ${log_folder}/sbatch_runner.log

#submit sbatch and pass args
#-o and -e pass the file locations for std out/error
#--export additional variables to pass to the sbatch script
sbatch \
-t ${walltime} \
-N 1 \
-n 1 \
--cpus-per-task ${threads} \
--mem ${mem}gb \
-o ${log_folder}/${step}_o_%j \
-e ${log_folder}/${step}_e_%j \
--export REF_GFF=${ref_gff},REF_FA=${ref_fa},TARGET_FA=${target_fa},OUTPUT_DIR=${output_dir},OUTPUT_PREFIX=${output_prefix},THREADS=${threads},conda_enviro=${conda_enviro} \
--account $account_department \
$script_to_sbatch

echo ""
echo "Job submitted! Monitor with: squeue -u \$USER"
echo "Check logs in: $log_folder"
