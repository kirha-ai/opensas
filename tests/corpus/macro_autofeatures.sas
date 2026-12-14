/* GAP-macroautofeatures (tick234 F5/F6/F7): documented automatic macro vars
   seeded (&SYSSCPL/&SYSCC/&SYSRC/&SYSLAST/&SYSNOBS), %SYSGET reads the host
   environment, %PUT _USER_ dumps the user globals to the log. The %PUT dump
   itself goes to the SAS log (stderr); FILE PRINT puts the seeded/read values
   on stdout. No .log here: the dump holds the machine's HOME. */
%let home = %sysget(HOME);
%global g;
%let g = 42;
%put _user_;
data _null_;
  file print;
  if length(trim("&sysscpl")) > 0 then put 'SYSSCPL-OK';
  if length(trim("&home")) > 0 then put 'SYSGET-OK';
  if "&syscc" = "0" and "&sysrc" = "0" then put 'CODES-OK';
  put "g=&g";
run;
