#!/bin/bash
#set -xe
set -xeuo pipefail

usage="USAGE:
bash 41b-SNP_filter_identity_sbatch.sh <regions_list.txt> <input_dir> <output_dir> <min_qual> <min_dp> <max_missing> <min_mac> <exclude_samples.txt|none> <walltime> <memory> <account_department>

Example:
bash 41b-SNP_filter_identity_sbatch.sh regions.txt ./snps_raw ./snps_filtered_identity 30 5 0.1 3 none 2:00:00 8 AccountString

Arguments:
  regions_list.txt    - Same regions list used for step 1 (40-SNP_call), one array task per line
  input_dir           - Directory containing the '<region>.raw.vcf.gz' files from step 1 (step 1's output_dir)
  output_dir          - Directory for per-region filtered VCF files
  min_qual            - Keep only sites with QUAL >= this (e.g. 30)
  min_dp              - Set genotypes with FORMAT/DP < this to missing before the missing data filter (e.g. 5)
  max_missing         - Remove sites where more than this fraction of samples have a missing genotype,
                         counted after depth masking (e.g. 0.1 = keep sites called in at least 90% of samples)
  min_mac             - Minimum minor allele count (allele copies, so a homozygous sample counts 2 and a het 1).
                         3 = minor allele seen in at least 2 samples; removes single-sample errors without
                         removing variants shared by a group of samples (e.g. one seed lot). 0 = no filter
  exclude_samples.txt - File of sample names to remove (one per line), e.g. poor samples found with
                         40b-SNP_missingness, or 'none' to keep every sample
  walltime            - Job walltime (HH:MM:SS format)
  memory              - Memory in GB per job
  account_department  - SLURM account/department name

Alternative to step 2 (41-SNP_filter) that adds a QUAL filter, per-genotype
depth masking, sample removal and a minor allele count filter in place of the
minor allele frequency filter - suited to checking line identity and
introgressions, where a real variant may be carried by only a small group of
samples. Writes '<region>.filtered.vcf.gz' like step 2, so step 3
(42-SNP_merge) runs on its output_dir unchanged. A second job runs after
the array and writes 'sample_missingness_filtered.tsv': each sample's
missing genotypes in the filtered SNPs, worst first.
Only run this once every step 1 array task has completed successfully."

#define step in the pipeline - should be the same name as the script
step=41b-SNP_filter_identity

######### Setup ################
if [ "$#" -lt "11" ]
then
echo "$usage"
exit -1
fi

regions_list=$1
input_dir=$2
output_dir=$3
min_qual=$4
min_dp=$5
max_missing=$6
min_mac=$7
exclude_samples=$8
walltime=$9
mem=${10}
account_department=${11}

echo "Submitting regions listed in '$regions_list' for SNP filtering"
echo "Input directory: '$input_dir'"
echo "Output directory: '$output_dir'"
echo "Min QUAL: '$min_qual'"
echo "Min genotype depth: '$min_dp'"
echo "Max missing: '$max_missing'"
echo "Min minor allele count: '$min_mac'"
echo "Exclude samples: '$exclude_samples'"

#check inputs exist
if [ ! -f "$regions_list" ]; then
    echo "ERROR: Regions list not found: $regions_list"
    exit -1
fi
if [ ! -d "$input_dir" ]; then
    echo "ERROR: Input directory not found: $input_dir"
    exit -1
fi
if [ "$exclude_samples" != "none" ] && [ ! -f "$exclude_samples" ]; then
    echo "ERROR: Exclude samples file not found: $exclude_samples (use 'none' to keep every sample)"
    exit -1
fi

#number of regions
# sbatch --array only takes a range; to handle 1 region, just use '1'
number_of_regions=`wc -l $regions_list | awk '{print $1}'`
if [[ "$number_of_regions" -eq 1 ]]
then
sbatch_t=1
else
sbatch_t="1-${number_of_regions}"
fi
echo "Number of regions: $number_of_regions"
echo "Argument to be passed to sbatch --array is '$sbatch_t'"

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
if [ "$exclude_samples" != "none" ]; then
    cp $exclude_samples ${log_folder}/exclude_samples.txt
fi

#submit sbatch and pass args
#-o and -e pass the file locations for std out/error
#--export additional variables to pass to the sbatch script including the array list and the dir structures
#--parsable prints just the job ID, so the report job below can wait for it
array_job_id=$(sbatch --parsable --array $sbatch_t \
-t ${walltime} \
-N 1 \
-n 1 \
--cpus-per-task 1 \
--mem ${mem}gb \
-o ${log_folder}/${step}_o_%A_%a \
-e ${log_folder}/${step}_e_%A_%a \
--export REGIONS_LIST=${regions_list},INPUT_DIR=${input_dir},OUTPUT_DIR=${output_dir},MIN_QUAL=${min_qual},MIN_DP=${min_dp},MAX_MISSING=${max_missing},MIN_MAC=${min_mac},EXCLUDE_SAMPLES=${exclude_samples} \
--account $account_department \
$script_to_sbatch)
#strip the cluster name if sbatch added one ('<id>;<cluster>')
array_job_id=${array_job_id%%;*}
echo "Filter array job ID: $array_job_id"

#per-sample missing data report, combining every region; runs once all array tasks succeed
#--kill-on-invalid-dep=yes cancels it if any array task fails, rather than leaving it pending
report_script=${scriptdir}/${step}_report.sh
cat $report_script > ${log_folder}/report_script.log
sbatch \
--dependency=afterok:${array_job_id} \
--kill-on-invalid-dep=yes \
-t 1:00:00 \
-N 1 \
-n 1 \
--cpus-per-task 1 \
--mem 2gb \
-o ${log_folder}/${step}_report_o_%j \
-e ${log_folder}/${step}_report_e_%j \
--export REGIONS_LIST=${regions_list},OUTPUT_DIR=${output_dir} \
--account $account_department \
$report_script

echo ""
echo "Jobs submitted! Monitor with: squeue --me"
echo "Check logs in: $log_folder"
echo "Per-sample missing data report (once all regions finish): ${output_dir}/sample_missingness_filtered.tsv"
