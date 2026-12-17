/* CASE biplot */
%biplot(data=crime,var=murder rape robbery assault burglary larceny auto,
    id=st,factype=SYM,std=STD);
run;
%book_rows(biplot,57);
%book_rows(bianno,71);

/* CASE boxaxis */
%boxanno(data=auto,xvar=price,yvar=weight,out=auto_planes);
%boxaxis(data=auto,var=mpg,baxis=z,oaxis=y,paxis=x,pos=99,out=auto_z);
data auto_boxanno;
    set auto_planes auto_z;
run;
data auto_3d;
    set auto;
    length marker $8 marker_color $8;
    if origin='A' then do; marker='SQUARE'; marker_color='GREEN'; end;
    else if origin='E' then do; marker='BALL'; marker_color='RED'; end;
    else if origin='J' then do; marker='FLAG'; marker_color='BLUE'; end;
run;
%book_rows(auto_3d,74);
title 'Weight, Price and Gas Mileage';
proc g3d data=auto_3d;
    scatter weight*price=mpg / annotate=auto_boxanno caxis=black
        shape=marker color=marker_color size=.6;
run;
quit;

/* CASE boxanno */
%boxanno(data=nations,xvar=income,yvar=imr);
run;
%book_rows(boxanno);
title 'Infant mortality rate and income';
proc gplot data=nations;
    plot imr*income / annotate=boxanno frame;
    symbol1 v=dot i=none;
run;
quit;

/* CASE boxplot */
%boxplot(data=nations,class=region,var=imr,id=nation,notch=1,width=.4,
    f=.4,fn=sqrt(n),classfmt=region.,varlab=Infant Mortality Rate,classlab=Region);
%book_rows(boxstat,4);

/* CASE nvar */
%if %nvar(sepallen sepalwid petallen petalwid) ne 4 %then %do;
    %put ERROR: NVAR returned an incorrect variable count.;
%end;

/* CASE contour */
title 'Iris data with 75% data ellipsoids';
%contour(data=iris,x=petalwid,y=sepalwid,group=species,pvalue=.75,all=yes);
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
goptions vpos=60;
%dotplot(data=duncan,yvar=job,xvar=prestige,ysortby=educ,connect=NONE);

/* CASE makefmt */
%let val1=First;
%let val2=Second;
%let val3=Third;
%makefmt(3);
data _null_;
    if put(2,_yname_.) ne 'Second' then put 'ERROR: MAKEFMT generated incorrect labels.';
run;

/* CASE lowess_v5 */
%book_lowess_v5(data=auto,x=weight,y=mpg,id=model,out=smooth5,plot=yes);
%book_rows(smooth5,74);

/* CASE lowess_v6 */
%book_lowess_v6(data=wheat,x=year,y=yieldiff,out=smooth6,plot=yes);
%book_rows(smooth6,30);

/* CASE nqplot */
proc reg data=duncan noprint;
    model prestige=educ income;
    output out=diagnose rstudent=rstudent;
quit;
%nqplot(data=diagnose,var=rstudent,mu=MEAN,sigma=STD);
%book_rows(nqplot,45);

/* CASE outlier */
%outlier(data=teeth,var=v1-v8,id=mammal,out=chiplot);
run;
%book_rows(chiplot,32);
data teeth_labels;
    length function $8 text $16;
    set chiplot;
    if 0<=prob and prob<.05;
    xsys='2';
    ysys='2';
    y=dsq;
    n+1;
    if mod(n,2)=0 then do; x=.98*expected; position='4'; end;
    else do; x=1.02*expected; position='6'; end;
    function='LABEL';
    text=mammal;
    size=1.1;
run;
%book_rows(teeth_labels,3);
title 'Outlier plot for mammals'' teeth data';
axis1 label=(a=90 r=0 'Squared Distance');
axis2 order=(0 to 20 by 5) label=('Chi-square quantile');
proc gplot data=chiplot;
    plot dsq*expected=1 expected*expected=2 / overlay annotate=teeth_labels
        vaxis=axis1 haxis=axis2 vminor=1 hminor=4;
    symbol1 v=dot i=none;
    symbol2 v=none i=join c=red;
run;
quit;

/* CASE partial_v5 */
data duncan_partial;
    set duncan;
    case_label=strip(put(case,2.));
run;
%book_partial_v5(data=duncan_partial,yvar=prestige,xvar=educ income,id=case_label,label=ALL,out=part5);
%book_rows(part5,45);

/* CASE partial_v6 */
%book_partial_v6(data=duncan_partial,yvar=prestige,xvar=educ income,id=case_label,label=ALL,out=part6);
%book_rows(part6,45);

/* CASE scatmat */
%scatmat(data=iris,var=sepallen sepalwid petallen petalwid,group=spec_no);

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
proc sort data=auto(where=(nmiss(rep77,rep78)=0)) out=auto_ranked;
    by weight;
run;
data autot;
    set auto_ranked nobs=usable;
    if _n_<=15 or _n_>usable-15;
    price=-price;
    turn=-turn;
    gratio=-gratio;
run;
%book_rows(autot,30);
%stars(data=autot,var=gratio turn rep77 rep78 price mpg hroom rseat trunk weight length displa,
    id=model,minray=.1);

/* CASE symplot */
%symplot(data=wheat,var=yieldiff,plot=UPLO MIDSPR MIDZSQ POWER,trim=10 PCT);
%book_rows(symplot,12);

/* CASE twoway_v5 */
%book_twoway_v5(data=rt,var=SENT1 SENT2 SENT3,id=SUBJECT,response=Reaction Time,
    plot=FIT DIAGNOSE,name=BOOKTW5,gout=booktw5);
run;
quit;
%check_twoway;

/* CASE twoway_v6 */
%book_twoway_v6(data=rt,var=SENT1 SENT2 SENT3,id=SUBJECT,response=Reaction Time,
    plot=FIT DIAGNOSE,name=BOOKTW6,gout=booktw6);
run;
quit;
%check_twoway;
