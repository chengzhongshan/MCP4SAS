%macro book_rows(member, expected);
    %local handle rows close_rc;
    %let handle=%sysfunc(open(&member));
    %if not &handle %then %do;
        %put ERROR: Expected data set &member was not created.;
        %return;
    %end;
    %let rows=%sysfunc(attrn(&handle,nlobs));
    %let close_rc=%sysfunc(close(&handle));
    %put MCP4SAS_GRAPHICS_ROWS=&member &rows;
    %if not &rows %then %put ERROR: Data set &member is empty.;
    %else %if %length(&expected) %then %do;
        %if &rows ne &expected %then %put ERROR: Data set &member has &rows rows, expected &expected..;
    %end;
%mend;

data book_counts;
    length category $8;
    array vals[4] a b c d;
    do row=1 to 4;
        category=cats('Group ',row);
        do col=1 to 4;
            vals[col]=7+4*row+3*col+mod(row*col,5)+2*(row=col);
        end;
        output;
    end;
    drop row col;
run;

/* Friendly (1991), Table 7.2. Observations are subjects, columns are sentences. */
data rt;
    input SUBJECT $ SENT1 SENT2 SENT3;
datalines;
SUBJ1 1.7 1.9 2.0
SUBJ2 4.4 4.5 5.7
SUBJ3 6.6 7.4 10.5
;
run;

%macro check_twoway;
    %book_rows(compare,9);
    %book_rows(book_reaction_ticks,7);
    data _null_;
        set book_reaction_ticks;
        put 'MCP4SAS_REACTION_TICK=' tick;
    run;
    data _null_;
        set compare end=last_cell;
        array fitted[9] _temporary_
            (1.13333333333333 1.5 2.96666666666667 4.13333333333333 4.5
             5.96666666666667 7.43333333333333 7.8 9.26666666666667);
        retain sse sum_cr sum_cc nsegments 0;
        if _n_<=9 then do;
            if nmiss(fit,data,residual,compare)>0 or abs(fit-fitted[_n_])>1e-10 then
                put 'ERROR: TWOWAY fitted value differs from Output 7.25.';
        end;
        sse + residual**2;
        sum_cr + compare*residual;
        sum_cc + compare**2;
        nsegments + (abs(residual)>0.2408720609241581);
        if last_cell then do;
            ssnon=sum_cr**2/sum_cc;
            tukey_f=ssnon/((sse-ssnon)/3);
            if abs(tukey_f-64.79347495924)>1e-8 or nsegments ne 8 then
                put 'ERROR: TWOWAY test or displayed residual count differs from the book.';
        end;
    run;
%mend;
