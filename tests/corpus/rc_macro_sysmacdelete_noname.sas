/* GAP-emptyrest: `%sysmacdelete;` without a name. SAS 9.4M9 run (log lines
   below are its text): the `;` is taken as the name and SAS keeps reading for
   the end of the statement — each macro statement on the way is dropped with
   "Open code statement recursion detected." (neither %PUT runs), the next
   other text up to its `;` is swallowed as extraneous argument text (the DATA
   statement), then the invalid-name ERROR and the not-found WARNING for `;`.
   The PUT statement left behind is not valid in open code.
   expect-rc: 1 */
%sysmacdelete;
%put after1;
%put after2;
data _null_; put 'step ran'; run;
