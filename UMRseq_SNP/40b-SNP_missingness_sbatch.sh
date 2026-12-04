#!/bin/bash
#set -xe
set -xeuo pipefail

usage="USAGE:
bash 40b-SNP_missingness_sbatch.sh <regions_list.txt> <input_dir> <output_dir> <min_qual> <min_dp> <walltime> <memory> <account_department>

Example:
bash 40b-SNP_missingness_sbatch.sh regions.txt ./snps_raw ./snps_missingness 30 5 4:00:00 16 AccountString

Arguments:
  regions_list.txt    - Same regions list used for step 1 (40-SNP_call)
  input_dir           - Directory containing the '<region>.raw.vcf.gz' files from step 1 (step 1's output_dir)
  output_dir          - Directory for the combined VCFs and missingness tables
  min_qual            - Keep only sites with QUAL >= this (e.g. 30)
  min_dp              - For the depth-masked version, set genotypes with FORMAT/DP < this to missing (e.g. 5)
  walltime            - Job walltime (HH:MM:SS format)
  memory              - Memory in GB
  account_department  - SLURM account/department name

Optional QC step between step 1 (40-SNP_call) and step 2 (41-SNP_filter):
combines every region's raw calls into one VCF of biallelic SNPs with
QUAL >= min_qual, makes a copy with low-depth genotypes set to missing, and
reports per-sample missingness and how many sites survive a range of
missing data thresholds, for both versions. Use it to find poor samples and
choose max_missing for step 2. Single job (not an array). Only run this once
every step 1 array task has completed successfully."

#define step in the pipeline - should be the same name as the script
step=40b-SNP_missingness

######### Setup ################
if [ "$#" -lt "8" ]
then
echo "$usage"
exit -1
fi

regions_list=$1
input_dir=$2
output_dir=$3
min_qual=$4
min_dp=$5
walltime=$6
mem=$7
account_department=$8

echo "Regions list: '$regions_list'"
echo "Input directory: '$input_dir'"
echo "Output directory: '$output_dir'"
echo "Min QUAL: '$min_qual'"
echo "Min genotype depth: '$min_dp'"

#check inputs exist
if [ ! -f "$regions_list" ]; then
    echo "ERROR: Regions list not found: $regions_list"
    exit -1
fi
if [ ! -d "$input_dir" ]; then
    echo "ERROR: Input directory not found: $input_dir"
    exit -1
fi

#check every region's raw VCF from step 1 is present, so a missing one fails now rather than mid-job
missing=0
while IFS= read -r region; do
    [ -z "$region" ] && continue
    if [ ! -f "${input_dir}/${region}.raw.vcf.gz" ]; then
        echo "ERROR: Raw VCF not found (did step 1 finish for this region?): ${input_dir}/${region}.raw.vcf.gz"
        missing=$((missing + 1))
    fi
done < "$regions_list"
if [ "$missing" -gt 0 ]; then
    echo "ERROR: $missing region VCF(s) missing"
    exit -1
fi

#find script to run, makes it file system agnostic
if
[[ $OSTYPE == darwin* ]]
then
readlink=$(which greadlink)
scriptdir="$(dirname $($readlink -f $0))"
else
scriptdir="$(dirname $(readlink -f $0))"
fi

########## Run #################

#make logs folder if it doesnt exist yet
mkdir -p logs

timestamp=$(date +%Y%m%d-%H%M%S)

#make output dir if it doesnt exist yet
mkdir -p $output_dir

#make logs folder, timestamped
log_folder=logs/${timestamp}_${step}
mkdir $log_folder

#script path and cat a record of what was run
script_to_sbatch=${scriptdir}/${step}.sh
cat $script_to_sbatch > ${log_folder}/script.log
cat $0 > ${log_folder}/sbatch_runner.log
cp $regions_list ${log_folder}/regions_list.txt

#submit sbatch (single job, no array - needs every region at once)
#-o and -e pass the file locations for std out/error
#--export additional variables to pass to the sbatch script
sbatch \
-t ${walltime} \
-N 1 \
-n 1 \
--cpus-per-task 2 \
--mem ${mem}gb \
-o ${log_folder}/${step}_o_%j \
-e ${log_folder}/${step}_e_%j \
--export REGIONS_LIST=${regions_list},INPUT_DIR=${input_dir},OUTPUT_DIR=${output_dir},MIN_QUAL=${min_qual},MIN_DP=${min_dp} \
--account $account_department \
$script_to_sbatch

echo ""
echo "Job submitted! Monitor with: squeue --me"
echo "Check logs in: $log_folder"
