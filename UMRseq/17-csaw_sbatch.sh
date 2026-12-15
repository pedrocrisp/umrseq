#!/bin/bash
#set -xe
set -xeuo pipefail

usage="USAGE:
bash 17-csaw_sbatch.sh <contrasts_list.txt> <walltime> <memory> <DMR_contrasts_table_file>
<sample_metadata.tsv> <path_to_data_files> <bam_suffix> <blacklist> <filter_FC> <bin_size>
<window_spacing> <account_department>

Example:
bash 17-csaw_sbatch.sh contrasts.txt 12:00:00 40 bams_for_csaw/DMR_tests_combos_table.tsv \\
    bams_for_csaw/sample_metadata.tsv bams_for_csaw _sorted.bam ~/refseqs/maize/blacklist.bed \\
    3 100 50 AccountString

Arguments:
  contrasts_list.txt        - One contrast name (test_name) per line, one array task each.
                              Relative to the directory you submit from
  walltime                  - Job walltime (HH:MM:SS format)
  memory                    - Memory in GB per job
  DMR_contrasts_table_file  - TSV with columns test_name, sample1, sample2; sample1/sample2
                              are group names from the metadata table
  sample_metadata.tsv       - TSV with a header line and columns sample, group, replicate
                              (other columns ignored). Each row is one BAM:
                              <path_to_data_files>/<sample><bam_suffix>
  path_to_data_files        - Folder containing the BAMs (and their .bai or .csi indexes)
  bam_suffix                - Text after the sample name in each BAM file name, e.g. _sorted.bam
  blacklist                 - BED (or other rtracklayer-readable) file of regions to exclude
  filter_FC                 - Keep windows at least this fold above the 2 kb background (e.g. 3)
  bin_size                  - csaw window width in bp (e.g. 100)
  window_spacing            - csaw window step in bp (e.g. 50)
  account_department        - SLURM account/department name

The job runs from 'analysis/', so relative paths for the contrasts table,
metadata table, data folder and blacklist are relative to 'analysis/'.
Results go to analysis/<path_to_data_files>_CSAW17/.
"

# <genome_annotation> <chromosome_sizes> <TE_annotation>

#define step in the pipeline - should be the same name as the script
step=17-csaw

######### Setup ################
# check the number of arguments before reading them (with set -u, reading a
# missing one would stop the script before the usage message)
if [ "$#" -lt "12" ]
then
echo "$usage"
exit -1
fi

sample_list=$1
walltime=$2
mem=$3
DMR_contrasts_table_file=$4
sample_metadata=$5
path_to_data_files=$6
bam_suffix=$7
blacklist=$8
filter_FC=$9
bin_size=${10}
window_spacing=${11}
# genome_annotation=${12}
# chromosome_sizes=${13}
# TE_annotation=${14}
account_department=${12}

echo "CSAW '$sample_list' "
cat $sample_list
echo "Contrasts table: '$DMR_contrasts_table_file'"
echo "Sample metadata: '$sample_metadata'"
echo "Data folder: '$path_to_data_files'"
echo "BAM suffix: '$bam_suffix'"
echo "Blacklist: '$blacklist'"

#check inputs exist
#the job runs from analysis/, so relative paths (other than the contrasts list) are under analysis/
from_analysis() {
    case "$1" in
        /*) echo "$1" ;;
        *)  echo "analysis/$1" ;;
    esac
}
if [ ! -f "$sample_list" ]; then
    echo "ERROR: Contrasts list not found: $sample_list"
    exit -1
fi
for f in "$DMR_contrasts_table_file" "$sample_metadata" "$blacklist"; do
    if [ ! -f "$(from_analysis "$f")" ]; then
        echo "ERROR: File not found: $(from_analysis "$f") (relative paths are read from analysis/)"
        exit -1
    fi
done
if [ ! -d "$(from_analysis "$path_to_data_files")" ]; then
    echo "ERROR: Data folder not found: $(from_analysis "$path_to_data_files") (relative paths are read from analysis/)"
    exit -1
fi

#number of samples
number_of_samples=`wc -l $sample_list | awk '{print $1}'`
if [[ "$number_of_samples" -eq 1 ]]
then
sbatch_t=1
else
sbatch_t="1-${number_of_samples}"
fi
echo "argument to be passed to sbatch -t is '$sbatch_t'"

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

#make log and analysis folders
#make logs folder if it doesnt exist yet
mkdir -p logs

timestamp=$(date +%Y%m%d-%H%M%S)

#make analysis dir if it doesnt exist yet
analysis_dir=analysis
mkdir -p $analysis_dir

#make trimmgalore logs folder, timestamped
log_folder=logs/${timestamp}_${step}
mkdir $log_folder

#script path and cat a record of what was run
script_to_sbatch=${scriptdir}/${step}.sh
cat $script_to_sbatch > ${log_folder}/script.log
cat $0 > ${log_folder}/sbatch_runner.log
cp $sample_list ${log_folder}/contrasts_list.txt
cp "$(from_analysis "$DMR_contrasts_table_file")" ${log_folder}/contrasts_table.tsv
cp "$(from_analysis "$sample_metadata")" ${log_folder}/sample_metadata.tsv

#submit sbatch and pass args
#-o and -e pass the file locations for std out/error
#--export additional variables to pass to the sbatch script including the array list and the dir structures
sbatch --array $sbatch_t \
-t ${walltime} \
-N 1 \
-n 1 \
--cpus-per-task 2 \
--mem ${mem}gb \
-o ${log_folder}/${step}_o_%A_%a \
-e ${log_folder}/${step}_e_%A_%a \
--export LIST=${sample_list},DMR_contrasts_table_file=$DMR_contrasts_table_file,sample_metadata=$sample_metadata,path_to_data_files=$path_to_data_files,bam_suffix=$bam_suffix,blacklist=$blacklist,filter_FC=$filter_FC,bin_size=$bin_size,window_spacing=$window_spacing,scriptdir=${scriptdir} \
--account $account_department \
$script_to_sbatch
