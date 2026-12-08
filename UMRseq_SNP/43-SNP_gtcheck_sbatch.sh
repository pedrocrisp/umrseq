#!/bin/bash
#set -xe
set -xeuo pipefail

usage="USAGE:
bash 43-SNP_gtcheck_sbatch.sh <input.vcf.gz> <output_dir> <out_prefix> <sample_groups.tsv|none> <min_sites> <walltime> <memory> <account_department>

Example:
bash 43-SNP_gtcheck_sbatch.sh ./snps_merged_identity/all_samples.snps.nohet.vcf.gz ./snps_gtcheck all_samples sample_groups.tsv 1000 2:00:00 8 AccountString

Arguments:
  input.vcf.gz        - SNP VCF to compare samples on, e.g. step 3's '<out_prefix>.snps.nohet.vcf.gz'
  output_dir          - Directory for the gtcheck output, tables and heatmap
  out_prefix          - Prefix for output file names
  sample_groups.tsv   - Tab-separated file with a header line and columns 'sample' and 'group'
                         (e.g. the line each sample is labelled as; extra columns are ignored),
                         or 'none'. With groups, the heatmap is coloured by group and each sample
                         is checked against its labelled group
  min_sites           - Pairs compared at fewer than this many sites (both samples called) are
                         treated as unknown (e.g. 1000)
  walltime            - Job walltime (HH:MM:SS format)
  memory              - Memory in GB
  account_department  - SLURM account/department name

Optional step after step 3 (42-SNP_merge): compares every pair of samples
with 'bcftools gtcheck' (count of differing genotypes at sites where both are
called), then 43-SNP_gtcheck_heatmap.R turns this into a discordance
(fraction of differing genotypes) matrix, a clustered heatmap and a
per-sample summary of nearest samples and group matches. Single job."

#define step in the pipeline - should be the same name as the script
step=43-SNP_gtcheck

######### Setup ################
if [ "$#" -lt "8" ]
then
echo "$usage"
exit -1
fi

input_vcf=$1
output_dir=$2
out_prefix=$3
sample_groups=$4
min_sites=$5
walltime=$6
mem=$7
account_department=$8

echo "Input VCF: '$input_vcf'"
echo "Output directory: '$output_dir'"
echo "Output prefix: '$out_prefix'"
echo "Sample groups: '$sample_groups'"
echo "Min sites per pair: '$min_sites'"

#check inputs exist
if [ ! -f "$input_vcf" ]; then
    echo "ERROR: Input VCF not found: $input_vcf"
    exit -1
fi
if [ "$sample_groups" != "none" ] && [ ! -f "$sample_groups" ]; then
    echo "ERROR: Sample groups file not found: $sample_groups (use 'none' for no groups)"
    exit -1
fi
if ! [[ "$min_sites" =~ ^[0-9]+$ ]]; then
    echo "ERROR: min_sites must be a whole number: $min_sites"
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
cat ${scriptdir}/${step}_heatmap.R > ${log_folder}/heatmap_script.log
cat $0 > ${log_folder}/sbatch_runner.log
if [ "$sample_groups" != "none" ]; then
    cp $sample_groups ${log_folder}/sample_groups.tsv
fi

#submit sbatch (single job)
#-o and -e pass the file locations for std out/error
#--export additional variables to pass to the sbatch script
#SCRIPT_DIR lets the job find the R script (SLURM runs a copy of the job script from elsewhere)
sbatch \
-t ${walltime} \
-N 1 \
-n 1 \
--cpus-per-task 1 \
--mem ${mem}gb \
-o ${log_folder}/${step}_o_%j \
-e ${log_folder}/${step}_e_%j \
--export INPUT_VCF=${input_vcf},OUTPUT_DIR=${output_dir},OUT_PREFIX=${out_prefix},SAMPLE_GROUPS=${sample_groups},MIN_SITES=${min_sites},SCRIPT_DIR=${scriptdir} \
--account $account_department \
$script_to_sbatch

echo ""
echo "Job submitted! Monitor with: squeue --me"
echo "Check logs in: $log_folder"
