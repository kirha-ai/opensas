/* GAP-emptyoutputmore: %SYSMACDELETE deletes a session macro definition, and
   %SYSLPUT / %SYSRPUT / %COPY report what SAS reports when there is no
   SAS/CONNECT session and no stored macro catalog; none of them leaks to the
   step compiler as an invalid statement any more, and the step after them
   runs. Every log line below is the text of a SAS 9.4M9 run: a missing
   definition is a WARNING (not with / NOWARN), text after the name or an
   option other than NOWARN is ignored with a WARNING, an executing macro is
   an ERROR and stays defined, `1abc` is the invalid-name ERROR pair.
   The macro ERRORs make the exit code 1.
   expect-rc: 1 */
%macro foo; %put in foo; %mend;
%foo
%put exist1=%sysmacexist(foo);
%sysmacdelete foo;
%put exist2=%sysmacexist(foo);
%sysmacdelete foo;
%sysmacdelete foo / nowarn;
%macro bar; %put in bar; %mend;
%sysmacdelete BAR;
%put exist3=%sysmacexist(bar);
%macro o1; %put o1; %mend;
%macro o2; %put o2; %mend;
%sysmacdelete o1 o2;
%put exist4=%sysmacexist(o1) %sysmacexist(o2);
%sysmacdelete o1 / badopt;
%let nm=o2;
%sysmacdelete &nm;
%put exist6=%sysmacexist(o2);
%sysmacdelete 1abc;
%macro baz; %sysmacdelete baz; %put inside baz; %mend;
%baz
%put exist7=%sysmacexist(baz);
%macro outer; %inner %put back in outer; %mend;
%macro inner; %sysmacdelete outer; %put in inner; %mend;
%outer
%put exist8=%sysmacexist(outer);
%let x=1;
%syslput a=&x;
%syslput c=3 / remote=srv;
%sysrput b=2;
%copy plain / source;
%copy;
data _null_; put 'step ran'; run;
