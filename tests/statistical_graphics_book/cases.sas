/* CASE biplot */
%biplot(data=duncan,var=income educ prestige,id=job);
run;
%book_rows(biplot,48);
%book_rows(bianno,54);

/* CASE boxaxis */
%boxaxis(data=iris,var=sepallen,baxis=x,oaxis=y,paxis=z,out=boxaxis3d);
%book_rows(boxaxis3d);
proc g3d data=iris;
    scatter sepalwid*sepallen=petallen / anno=boxaxis3d;
run;
quit;

/* CASE boxanno */
%boxanno(data=iris,xvar=sepallen,yvar=sepalwid);
run;
%book_rows(boxanno,32);
proc gplot data=iris;
    plot sepalwid*sepallen / anno=boxanno;
    symbol1 v=dot i=none;
run;
quit;

/* CASE boxplot */
%boxplot(data=iris,class=species,var=petallen,notch=1,connect=1);
%book_rows(boxstat,3);

/* CASE nvar */
%if %nvar(sepallen sepalwid petallen petalwid) ne 4 %then %do;
    %put ERROR: NVAR returned an incorrect variable count.;
%end;

/* CASE contour */
%contour(data=iris,x=sepallen,y=sepalwid,group=spec_no,pvalue=.5 .9,all=yes);
%book_rows(contour);

/* CASE gensym_contour */
%book_gensym_contour(n=3,h=1.2,symbols=circle square triangle);
proc gplot data=iris;
    plot sepalwid*sepallen=spec_no;
run;
quit;

/* CASE corresp_v5 */
%book_corresp_v5(data=book_counts,var=a b c d,id=category,out=coord5,anno=coordanno5);
run;
%book_rows(coord5,8);
%book_rows(coordanno5,8);

/* CASE corresp_v6 */
%book_corresp_v6(data=book_counts,var=a b c d,id=category,out=coord6,anno=coordanno6);
run;
%book_rows(coord6,8);
%book_rows(coordanno6,8);

/* CASE density */
data book_density;
    set wheat(rename=(yieldiff=x));
run;
%density(data=book_density);
%book_rows(densplot);

/* CASE dotplot */
data dotcities;
    set citytemp(obs=12);
run;
%dotplot(data=dotcities,xvar=january,yvar=city,ysortby=january);

/* CASE makefmt */
%let val1=First;
%let val2=Second;
%let val3=Third;
%makefmt(3);
data _null_;
    if put(2,_yname_.) ne 'Second' then put 'ERROR: MAKEFMT generated incorrect labels.';
run;

/* CASE lowess_v5 */
data book_lowess;
    set wheat;
    year_label=put(year,4.);
run;
%book_lowess_v5(data=book_lowess,x=rain,y=yieldiff,id=year_label,out=smooth5,plot=yes);
%book_rows(smooth5,30);

/* CASE lowess_v6 */
%book_lowess_v6(data=book_lowess,x=rain,y=yieldiff,id=year_label,out=smooth6,plot=yes);
%book_rows(smooth6,30);

/* CASE nqplot */
%nqplot(data=wheat,var=yieldiff);
%book_rows(nqplot,30);

/* CASE outlier */
%outlier(data=crime,var=murder rape robbery assault,id=state);
%book_rows(chiplot,50);

/* CASE partial_v5 */
%book_partial_v5(data=duncan,yvar=prestige,xvar=income educ,id=job,out=part5);
%book_rows(part5,45);

/* CASE partial_v6 */
%book_partial_v6(data=duncan,yvar=prestige,xvar=income educ,id=job,out=part6);
%book_rows(part6,45);

/* CASE scatmat */
%scatmat(data=iris,var=sepallen sepalwid petallen,group=spec_no);

/* CASE tdef */
proc greplay nofs tc=booktpl;
    %tdef(3,34,33);
quit;

/* CASE gensym_scatmat */
%book_gensym_scatmat(n=3,ht=1.2,symbols=circle square triangle);
proc gplot data=iris;
    plot sepalwid*sepallen=spec_no;
run;
quit;

/* CASE stars */
%stars(data=iris(obs=12),var=sepallen sepalwid petallen petalwid,id=species,across=4,down=3);

/* CASE symplot */
%symplot(data=wheat,var=yieldiff,plot=UPLO MIDSPR MIDZSQ POWER,trim=10 PCT);
%book_rows(symplot,12);

/* CASE twoway_v5 */
%book_twoway_v5(data=book_response,var=a b c d,id=category,plot=FIT DIAGNOSE,name=BOOKTW5,gout=booktw5);

/* CASE twoway_v6 */
%book_twoway_v6(data=book_response,var=a b c d,id=category,plot=FIT DIAGNOSE,name=BOOKTW6,gout=booktw6);
