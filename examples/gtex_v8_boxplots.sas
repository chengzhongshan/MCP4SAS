/* Submit examples/sas_macros/Boxplots4GenesInGTExV8.sas first in this
   session, or concatenate it with this file as shown in the GTEx guide.
   Change the path below if your prepared files are in a different folder. */
libname GTEx "%sysget(HOME)/data/GTEx_V8" access=readonly;
%let genes=MAP3K19 CXCR4;

/* The first call also saves all samples in WORK.TGT for the second plot. */
%Boxplots4GenesInGTExV8(
  genes=&genes, dsdout=exp, bysex=0,
  UseGeneratedDsd=0, Lib4PreviousDsd=GTEx,
  boxplot_width=1100, boxplot_height=900
);

%Boxplots4GenesInGTExV8(
  genes=&genes, dsdout=exp_sex, bysex=1,
  UseGeneratedDsd=1, Lib4PreviousDsd=work, PreviousDsd=tgt,
  WhereFilters4Boxplot=%str(cluster in ('Testis' 'Lung')),
  boxplot_width=800, boxplot_height=800
);

proc sql;
  select rownames as Gene, count(*) as Observations,
         count(distinct seq_id) as Samples, count(distinct cluster) as Tissues,
         sum(missing(exp)) as MissingValues,
         max(abs(exp-log2(tpm+1))) as MaxLogDifference
  from work.exp
  group by new_rownames, rownames
  order by new_rownames;
quit;
