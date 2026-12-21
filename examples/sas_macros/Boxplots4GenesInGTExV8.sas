/* GTEx V8. Input order is the panel order. No implicit full-matrix download.
   UseGeneratedDsd=0 reads small sample-keyed TPM files (prepare_gtex_v8.pl)
   or a pre-existing wide expression table plus headers and UMAP.
   UseGeneratedDsd=1 reads only the named long table, already on log2(TPM+1).
   All processing uses WORK. No permanent input table is rewritten.
   See examples/gtex_v8_boxplots.sas for a two-plot example. */
%macro Boxplots4GenesInGTExV8(
 genes=MAP3K19 R3HDM1, dsdout=exp, bysex=1, UseGeneratedDsd=0,
 PreviousDsd=tgt, Lib4PreviousDsd=GTEx, WhereFilters4Boxplot=%str(),
 boxplot_width=1200, boxplot_height=1000, replace=0);
 %local _lib _source _base _out _group _gl _ng _i _g _list _files _miss
        _p _k _h _rc _v _num _bad _n _ids _rows _groups _title
        _f _nb _xi _dup _ref;
 %let _lib=%upcase(&Lib4PreviousDsd);
 %let _gl=%upcase(%sysfunc(compbl(%superq(genes))));
 %let _ng=%sysfunc(countw(%superq(_gl),%str( )));
 %if &_ng=0 or %length(%superq(_lib))=0 or %length(%superq(dsdout))=0 %then %do;
   %put ERROR: GTEX_V8 Specify genes, Lib4PreviousDsd and dsdout.; %return;
 %end;
 %if not %sysfunc(prxmatch(%str(/^[A-Z_][A-Z_0-9]{0,7}$/),%superq(_lib))) %then %do;
   %put ERROR: GTEX_V8 Invalid library name.; %return;
 %end;
 %if %sysfunc(libref(&_lib)) ne 0 %then %do;
   %put ERROR: GTEX_V8 Assign libname &_lib in the current SAS session.; %return;
 %end;
 %if not %sysfunc(prxmatch(%str(/^(WORK\.)?[A-Z_][A-Z_0-9]{0,31}$/i),%superq(dsdout))) %then %do;
   %put ERROR: GTEX_V8 Use a WORK member name for dsdout. Save a separate copy for later sessions.; %return;
 %end;
 %let _out=WORK.%upcase(%scan(&dsdout,-1,.));
 %if %superq(UseGeneratedDsd)=0 and &_out=WORK.TGT %then %do;
   %put ERROR: GTEX_V8 WORK.TGT is reserved for unfiltered data. Choose another dsdout.; %return;
 %end;
 %if %superq(replace) ne 1 %then %do;
   %if %sysfunc(exist(&_out)) or (%superq(UseGeneratedDsd)=0 and %sysfunc(exist(work.tgt))) %then %do;
     %put ERROR: GTEX_V8 A WORK output already exists. Use a fresh session or specify replace=1.; %return;
   %end;
 %end;
 %if %superq(bysex)=1 %then %let _group=sex;
 %else %if %superq(bysex)=0 %then %let _group=Tissue;
 %else %do; %put ERROR: GTEX_V8 bysex must be 0 or 1.; %return; %end;
 %let _title=%sysfunc(propcase(&_group));
 %if not %length(%superq(boxplot_height)) %then %let boxplot_height=%eval(350*&_ng+180);
 %let _p=_gx%substr(%sysfunc(compress(%sysfunc(uuidgen()),%str(-))),1,10);
 %let _f=g%substr(&_p,4,6)x;
 %let _ref=%substr(&_p,2,8);
 %let _base=%sysfunc(pathname(&_lib));
 %let _files=1;
 %let _miss=;
 %let _list=; %let _dup=;
 %do _i=1 %to &_ng;
   %let _g=%qscan(%superq(_gl),&_i,%str( ));
   %if not %sysfunc(prxmatch(%str(/^[A-Z0-9][A-Z0-9_.-]{0,47}$/),%superq(_g))) %then %do;
     %put ERROR: GTEX_V8 Invalid gene symbol. Separate gene symbols with spaces.; %return;
   %end;
   %if &_i>1 and %index(%str( )%superq(_dup)%str( ),%str( )%superq(_g)%str( ))>0 %then %do;
     %put ERROR: GTEX_V8 Duplicate gene &_g..; %return;
   %end;
   %let _dup=&_dup &_g;
   %if &_i>1 %then %let _list=&_list%str(,);
   %let _list=&_list"&_g";
   %if %superq(UseGeneratedDsd)=0 %then %do;
     %if not %sysfunc(fileexist(%superq(_base)/gtex8_&_g..tsv.gz)) %then %do;
       %let _files=0; %let _miss=&_miss &_g;
     %end;
   %end;
 %end;

 %if %superq(UseGeneratedDsd)=1 %then %do;
   %if %length(%superq(PreviousDsd))=0 %then %do;
     %put ERROR: GTEX_V8 A previous long table is required.; %return;
   %end;
   %if not %sysfunc(nvalid(%superq(PreviousDsd),v7)) %then %do;
     %put ERROR: GTEX_V8 Specify only the member name in PreviousDsd.; %return;
   %end;
   %let _source=&_lib..%upcase(&PreviousDsd);
   %if %scan(&_out,2,.)=%upcase(&PreviousDsd) and %qupcase(%superq(_base))=%qupcase(%sysfunc(pathname(WORK))) %then %do;
     %put ERROR: GTEX_V8 Choose a different output to protect &_source..; %return;
   %end;
   %let _h=%sysfunc(open(&_source,i));
   %if &_h=0 %then %do;
     %put ERROR: GTEX_V8 Cannot read &_source.. Run with UseGeneratedDsd=0 first. No download attempted.; %return;
   %end;
   %let _bad=0;
   %do _i=1 %to 4;
     %let _v=%scan(rownames exp cluster &_group,&_i);
     %let _num=%sysfunc(varnum(&_h,&_v));
     %if &_num=0 %then %let _bad=1;
     %else %if &_i=2 %then %do;
       %if %sysfunc(vartype(&_h,&_num)) ne N %then %let _bad=1;
     %end;
   %end;
   %let _rc=%sysfunc(close(&_h));
   %if &_bad %then %do;
     %put ERROR: GTEX_V8 &_source must contain rownames, numeric exp, cluster and &_group..; %return;
   %end;
   %put NOTE: GTEX_V8 Reusing &_source without downloading or transforming its expression values.;
   data work.&_p.data;
     set &_source;
     rownames=upcase(scan(rownames,-1,'|'));
     new_rownames=whichc(strip(rownames),&_list);
     if new_rownames>0;
   run;
 %end;
 %else %if %superq(UseGeneratedDsd)=0 %then %do;
   %if &_files %then %do;
     %put NOTE: GTEX_V8 Reading &_ng compact TPM files from &_lib.. No full matrix download.;
     %do _i=1 %to &_ng;
       %let _g=%scan(&_gl,&_i,%str( ));
       filename &_ref zip "%superq(_base)/gtex8_&_g..tsv.gz" gzip;
       data work.&_p.r&_i;
         length rownames $48 seq_id $64 Tissue $80 cluster $120 sex $1;
         infile &_ref firstobs=2 dsd dlm='09'x lrecl=1024 truncover;
         input rownames :$48. seq_id :$64. tpm :best32. Tissue :$80. cluster :$120. sex :$1. xi;
         new_rownames=&_i;
         _invalid=(rownames ne "&_g" or missing(seq_id) or missing(cluster) or missing(Tissue)
             or sex not in ('M','F') or tpm<0 or tpm>1000000 or xi ne _n_);
       run;
       filename &_ref clear;
       %if &syserr>4 %then %goto clean;
       proc sql noprint;
         select count(*), count(distinct seq_id), sum(_invalid)
          into :_n trimmed,:_ids trimmed,:_bad trimmed from work.&_p.r&_i;
       quit;
       %if &_n ne 17382 or &_ids ne 17382 or &_bad ne 0 %then %do;
         %put ERROR: GTEX_V8 Incomplete or invalid GTEx V8 sample data for &_g..; %goto clean;
       %end;
     %end;
     data work.&_p.raw;
       set %do _i=1 %to &_ng; work.&_p.r&_i %end; ;
       drop _invalid;
     run;
     %if %sysfunc(exist(&_lib..umap)) %then %do;
       /* Match by sample ID, never by the order of metadata rows. */
       proc sql noprint;
         create table work.&_p.joined as select a.rownames,a.new_rownames,a.xi,a.tpm,b.*
          from work.&_p.raw as a inner join &_lib..umap as b
          on a.seq_id=b.seq_id and a.cluster=b.cluster and a.Tissue=b.Tissue and a.sex=b.sex;
         select count(*),count(distinct seq_id) into :_rows trimmed,:_ids trimmed from work.&_p.joined;
       quit;
       %if &_rows ne %eval(17382*&_ng) or &_ids ne 17382 %then %do;
         %put ERROR: GTEX_V8 Sample IDs or tissue and sex labels disagree with &_lib..UMAP.; %goto clean;
       %end;
     %end;
     %else %do;
       data work.&_p.joined; set work.&_p.raw; run;
     %end;
   %end;
   %else %do;
     %if %sysfunc(exist(&_lib..exp_all)) %then %let _source=&_lib..EXP_ALL;
     %else %if %sysfunc(exist(&_lib..target_genes)) %then %let _source=&_lib..TARGET_GENES;
     %else %let _source=;
     %if %length(&_source)=0 or not %sysfunc(exist(&_lib..headers)) or not %sysfunc(exist(&_lib..umap)) %then %do;
       %put ERROR: GTEX_V8 Missing TPM files for &_miss.. Run prepare_gtex_v8.pl for these genes. No full download attempted.;
       %goto clean;
     %end;
     %if &_out=&_source or &_out=&_lib..HEADERS or &_out=&_lib..UMAP %then %do;
       %put ERROR: GTEX_V8 Use a separate output name to protect the input tables.; %goto clean;
     %end;
     %put NOTE: GTEX_V8 Selecting genes from &_source with &_lib..HEADERS and &_lib..UMAP.;
     proc sql noprint;
       select count(*),count(distinct i),max(i),count(distinct colnames)
        into :_n trimmed,:_ids trimmed,:_xi trimmed,:_nb trimmed from &_lib..headers;
     quit;
     %if &_n=0 or &_ids ne &_n or &_xi ne &_n or &_nb ne &_n %then %do;
       %put ERROR: GTEX_V8 Invalid sample headers.; %goto clean;
     %end;
     data work.&_p.raw(keep=rownames xi new_rownames tpm);
       set &_source;
       rownames=upcase(scan(rownames,-1,'|'));
       new_rownames=whichc(strip(rownames),&_list);
       if new_rownames>0;
       array gxvalues[*] v1-v&_n;
       do xi=1 to dim(gxvalues);
         tpm=gxvalues[xi]; output;
       end;
     run;
     %if &syserr>4 %then %goto clean;
     proc sql noprint;
       select count(distinct rownames),count(*) into :_num trimmed,:_rows trimmed from work.&_p.raw;
     quit;
     %if &_num ne &_ng or &_rows ne %eval(&_ng*&_n) %then %do;
       %put ERROR: GTEX_V8 &_source lacks a unique match for each requested gene. Prepare &_miss with prepare_gtex_v8.pl. No download attempted.;
       %goto clean;
     %end;
     proc sql noprint;
       create table work.&_p.joined as select a.*,c.* from work.&_p.raw a
        inner join &_lib..headers b on a.xi=b.i
        inner join &_lib..umap c on b.colnames=c.seq_id;
       select count(*),count(distinct seq_id),sum(tpm<0)
         into :_rows trimmed,:_ids trimmed,:_bad trimmed from work.&_p.joined;
     quit;
     %if &_rows ne %eval(&_ng*&_n) or &_ids ne &_n or &_bad ne 0 %then %do;
       %put ERROR: GTEX_V8 Invalid expression values or unmatched sample IDs.; %goto clean;
     %end;
   %end;
   data work.&_p.data;
     set work.&_p.joined;
     if index(upcase(cluster),'OUTLIER')=0;
     exp=log2(tpm+1);
     label exp='log2(TPM + 1)';
   run;
 %end;
 %else %do;
   %put ERROR: GTEX_V8 UseGeneratedDsd must be 0 or 1.; %return;
 %end;
 %if &syserr>4 %then %goto clean;

 data work.&_p.plot;
   set work.&_p.data;
   %if %length(%superq(WhereFilters4Boxplot)) %then %do;
     where %unquote(&WhereFilters4Boxplot);
   %end;
   if not missing(cluster) and not missing(&_group) and not missing(exp);
 run;
 %if &syserr>4 %then %goto clean;
 proc sql noprint;
   select count(distinct new_rownames),count(*),count(distinct cluster)
    into :_num trimmed,:_rows trimmed,:_groups trimmed from work.&_p.plot;
 quit;
 %if &_num ne &_ng %then %do;
   %put ERROR: GTEX_V8 One or more genes absent after filtering. Check &_gl and WhereFilters4Boxplot.; %goto clean;
 %end;

 /* Sort tissues by the first gene's mean. Keep the other panels aligned. */
 proc sql noprint;
   create table work.&_p.order as select cluster,
      mean(case when new_rownames=1 then exp else . end) as _mean
     from work.&_p.plot group by cluster;
   create table work.&_p.sorted as select a.* from work.&_p.plot as a
     inner join work.&_p.order as b on a.cluster=b.cluster
     /* Keep the grouping variable in the same order within each tissue. */
     order by a.new_rownames,b._mean desc,a.cluster,a.&_group;
 quit;
 %if &sqlrc ne 0 %then %goto clean;
 proc format library=work;
   value &_f
   %do _i=1 %to &_ng;
     &_i="%scan(&_gl,&_i,%str( ))"
   %end; ;
 run;

 /* The full unfiltered long data can be reused with different plot filters. */
 %if %superq(UseGeneratedDsd)=0 %then %do;
   data work.tgt; set work.&_p.data; run;
 %end;
 data &_out; set work.&_p.sorted; run;
 %if &syserr>4 %then %goto clean;
 ods graphics on / width=&boxplot_width.px height=&boxplot_height.px;
 title "GTEx V8 gene expression";
 /* Set colors by sex even when the first tissue has only one group. */
 %if &bysex=1 %then %do;
   data work.&_p.colors;
     length id $5 value $1 fillcolor linecolor $8;
     id='gtsex';
     value='F'; fillcolor='CXCF655F'; linecolor='CX9D4946'; output;
     value='M'; fillcolor='CX6B80B8'; linecolor='CX435A91'; output;
   run;
 %end;
 proc sgpanel data=&_out
   %if &bysex=1 %then %do; dattrmap=work.&_p.colors %end;
   ;
   panelby new_rownames / columns=1 novarname onepanel uniscale=column sort=data
      headerattrs=(size=9pt weight=bold) nowall noborder noheaderborder;
   format new_rownames &_f..;
   vbox exp / group=&_group category=cluster
     %if &bysex=1 %then %do; groupdisplay=cluster grouporder=ascending attrid=gtsex %end;
     %else %do; groupdisplay=overlay %end;
     boxwidth=0.72 outlierattrs=(color=gray symbol=circle size=2)
     whiskerattrs=(color=gray thickness=1 pattern=1)
     medianattrs=(color=darkgreen thickness=1)
     meanattrs=(color=darkblue symbol=circlefilled size=3);
   colaxis discreteorder=data
     %if &_groups>8 %then %do; fitpolicy=rotatealways valuesrotate=vertical %end;
     %else %do; fitpolicy=splitrotate %end;
     valueattrs=(size=7pt) label=" ";
   rowaxis min=0 grid valueattrs=(size=8pt) labelattrs=(size=9pt) label="log2(TPM + 1)";
   keylegend / title="&_title" titleattrs=(size=7pt) valueattrs=(size=7pt);
 run;
 title;
 %if &syserr<=4 %then %put NOTE: GTEX_V8 Created &_out observations=&_rows tissues=&_groups order=&_gl..;
 proc catalog catalog=work.formats;
   delete &_f..format;
 quit;
 %clean:
 proc datasets lib=work nolist nowarn;
   delete &_p.:;
 quit;
%mend Boxplots4GenesInGTExV8;
