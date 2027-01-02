/* FEAT-prochttp (GH#138): mistakes in the PROC HTTP step itself are the
   user's (rc 1), and none of them sends a request.
   SAS 9.4 M9 (2026-12-31 runs):
     no URL=, url=""    ERROR: Must specify a URL.  /  ERROR: URL is empty.
                        &SYSERR 3000, SYS_PROCHTTP_STATUS_CODE does not exist
     url="ftp://…"      ERROR: The specified URI scheme is not supported.  /
                        ERROR: URL is empty.
     out=<unassigned>   ERROR: No logical assign for filename NEVERSET.
     an unknown option  SAS: ERROR 22-322 "Syntax error, expecting one of the
                        following: …" + ERROR 202-322 "The option or parameter
                        is not recognized" (Procedures Guide, HTTP Procedure,
                        Example 12); opensas names the option in one line.
   NOSYNTAXCHECK only so that every step is reached. expect-rc: 1 */
options nosyntaxcheck;
filename resp temp;
proc http method="get" out=resp; run;
%put syserr=&syserr exists=%symexist(SYS_PROCHTTP_STATUS_CODE);
proc http url="http://127.0.0.1:9/never" out=neverset; run;
proc http url="http://127.0.0.1:9/never" methdo="get" out=resp; run;
proc http url="http://127.0.0.1:9/never" out=resp; headers "Accept:"="text/csv"; run;
proc http url="http://127.0.0.1:9/never" out=resp; var x; run;
proc http url="ftp://127.0.0.1/never" out=resp; run;
proc http url="" out=resp; run;
%put exists=%symexist(SYS_PROCHTTP_STATUS_CODE);
