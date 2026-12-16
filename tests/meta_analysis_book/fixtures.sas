/* BOOK_CHAPTER 0 */
filename bookbone temp;
data _null_;
    infile datalines truncover;
    file bookbone;
    input;
    put _infile_;
datalines;
BOOK_BONE_ROWS
;
run;
data ch2.ex27;
    infile bookbone;
    input studyid n sex $ calcium r;
    z=0.5*log((1+r)/(1-r));
    wt=n-3;
    wtz=wt*z;
run;
proc summary data=ch2.ex27;
    var wt wtz;
    output out=ex213 sum=wtsum wtzsum;
run;

/* Fixed-effect inverse-variance pooling stand-in for the absent WAVGMETA. */
%macro book_wavgmeta(indata,outdata,kind,level,already_z=0);
    data book_weights;
        set &indata;
        where type=&kind;
        %if &kind=4 %then %do;
            weight=ne+nc-3;
            %if not &already_z %then %do;
                estimate=0.5*log((1+estimate)/(1-estimate));
            %end;
        %end;
        %else %do;
            weight=1/std**2;
        %end;
        weighted=weight*estimate;
    run;
    proc summary data=book_weights;
        var weighted weight;
        output out=book_pool sum=weighted precision;
    run;
    data &outdata;
        set book_pool;
        if precision<=0 then do;
            put 'ERROR: No positive precision in the book pooling fixture.';
            stop;
        end;
        type=&kind;
        estimate=weighted/precision;
        stdwavg=sqrt(1/precision);
        lower=estimate-probit((1+&level)/2)*stdwavg;
        upper=estimate+probit((1+&level)/2)*stdwavg;
        %if &kind=4 %then %do;
            estimate=2/(1+exp(-2*estimate))-1;
            lower=2/(1+exp(-2*lower))-1;
            upper=2/(1+exp(-2*upper))-1;
        %end;
        keep type estimate stdwavg lower upper;
    run;
%mend book_wavgmeta;

/* BOOK_CHAPTER 3 */
/* Synthetic confidence intervals for the absent Cohen 1983 input table. */
data ch3.cohen83;
    length study $12;
    do row=1 to 24;
        study=cats('Fixture ', row);
        effect=-0.35+0.045*row+0.18*sin(row);
        lower=effect-0.24-0.01*mod(row,5);
        upper=2*effect-lower;
        output;
    end;
    drop row;
run;

/* BOOK_CHAPTER 6 */
/* Synthetic rows for the .05 significance examples. */
data ch6.ex62;
    do row=1 to 13;
        ne=18+2*row;
        nc=19+row;
        sig=(row<=4);
        effect=0.91-0.105*row;
        if row>9 then effect=.;
        output;
    end;
    drop row;
run;
data ch6.ex64;
    do row=1 to 21;
        nn=94+12*row;
        sig=(row<=6);
        rr=0.27-0.057*row;
        if 11<=row then rr=.;
        output;
    end;
    drop row;
run;

/* BOOK_CHAPTER 7 */
/* Synthetic disjoint subsets with the sample sizes used in the listings. */
data ch7.ex71a;
    do row=1 to 9;
        estype=mod(row-1,3)+1;
        ne=28+row;
        nc=25+row;
        stat=0.44+0.38*cos(row);
        output;
    end;
    drop row;
run;
data ch7.ex71b;
    do row=1 to 4;
        ne=25+2*row;
        nc=24+row;
        sig=(row<4);
        effect=0.64-0.26*row;
        output;
    end;
    drop row;
run;
data ch7.data72a ch7.data72b ch7.data72c;
    do row=1 to 36;
        nn=80+3*row;
        rr=0.02+0.24*cos(row);
        sig=(mod(row,4) ne 0);
        if row<=12 then output ch7.data72a;
        else if row<=21 then output ch7.data72b;
        else output ch7.data72c;
    end;
    drop row;
run;
