# Liftoff: lift an annotation onto a new assembly

Lifts a GFF3/GTF annotation from a reference genome onto a target genome
with [Liftoff](https://github.com/agshumate/Liftoff), submitted as a single
SLURM job.

## Files

- `liftoff_sbatch.sh` - submission wrapper (checks inputs, submits the job)
- `liftoff.sh` - job script (runs liftoff)

Keep both in the same directory. Run the wrapper by its path from the
directory you want the `logs/` folder in.

## Setup

```bash
conda create -n liftover -c conda-forge -c bioconda \
    liftoff \
    minimap2 \
    samtools \
    -y
```

## Usage

```bash
bash ~/gitrepos/umrseq/tools/liftoff_sbatch.sh \
    reference.gff3 \
    reference_assembly.fa \
    target_assembly.fa \
    liftoff_out \
    target_lifted \
    8 \
    24:00:00 \
    64 \
    liftover \
    AccountString
```

Arguments (in this order): `<reference.gff> <reference_assembly.fa>
<target_assembly.fa> <output_dir> <output_prefix> <threads> <walltime>
<memory> <conda_enviro> <account>`.

The job runs:

```bash
liftoff -g reference.gff3 -o <prefix>.gff3 -u <prefix>_unmapped_features.txt \
    -dir <prefix>_intermediate_files -p <threads> -polish -copies \
    target_assembly.fa reference_assembly.fa
```

## Outputs (in `<output_dir>/`)

- `<prefix>.gff3` - lifted annotation
- `<prefix>.gff3_polished` - lifted annotation after polishing (start/stop
  codons and frame shifts re-aligned). Usually the one to use
- `<prefix>_unmapped_features.txt` - reference features that could not be lifted
- `<prefix>_intermediate_files/` - minimap2 alignments; can be deleted once
  you are happy with the result

Job logs are in `logs/<timestamp>_liftoff/`.

## Notes

- Liftoff builds a feature database next to the reference GFF
  (`reference.gff3_db`) and FASTA indexes (`.fai`) next to each assembly, so
  those directories need to be writable. The database is reused on later runs.
- `-copies` only reports extra copies with 100% sequence identity to the
  reference gene by default. Add `-sc 0.95` (for example) to the liftoff
  command in `liftoff.sh` to relax this.
- Memory and time depend on genome size. For large plant genomes start with
  ~64 GB and 24 h.
