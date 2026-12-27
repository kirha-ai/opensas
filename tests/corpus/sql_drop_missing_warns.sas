/* GAP-sqlupdatemore (SAS 9.4 run): DROP TABLE of a missing table is two
   WARNINGs ("File WORK.NOSUCH.DATA does not exist." / "Table WORK.NOSUCH has
   not been dropped."), not an ERROR; the step goes on and the other names in
   the list are dropped. Later steps run. */
data u; x=1; run;
proc sql; drop table nosuch, u; quit;
data _null_; e=exist('u'); put 'exist=' e 'still runs'; run;
