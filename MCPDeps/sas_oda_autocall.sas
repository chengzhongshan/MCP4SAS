%macro _mcp4sas_oda_autocall;
    %local dir dirref rc handle;
    %if %symexist(_mcp4sas_oda_autocall_ready) %then %return;
    %let dir=%sysfunc(pathname(HOME))/Macros;
    %let rc=%sysfunc(filename(dirref,%superq(dir)));
    %if &rc ne 0 %then %return;
    %let handle=%sysfunc(dopen(&dirref));
    %if &handle > 0 %then %let rc=%sysfunc(dclose(&handle));
    %let rc=%sysfunc(filename(dirref));
    %if &handle = 0 %then %return;

    /* Preserve the precedence of existing autocall libraries. */
    options append=(sasautos="%superq(dir)") mautosource mrecall;
    %global _mcp4sas_oda_autocall_ready;
    %let _mcp4sas_oda_autocall_ready=1;
%mend;
%_mcp4sas_oda_autocall;
%sysmacdelete _mcp4sas_oda_autocall;
