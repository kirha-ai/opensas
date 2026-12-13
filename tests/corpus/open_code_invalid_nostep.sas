/* BUG-opencodeinvalid: a program with no DATA or PROC step is not run as an
   anonymous DATA step. Every DATA-step statement in open code is
   "ERROR 180-322: Statement is not valid or it is used out of proper order."
   in SAS 9.4, one per statement, and none of them executes: the PUT below
   writes nothing. Global statements (OPTIONS, TITLE) stay valid.
   expect-rc: 1 */
options nodate;
title 'Open code';
x = 1;
put 'a';
retain z 1;
