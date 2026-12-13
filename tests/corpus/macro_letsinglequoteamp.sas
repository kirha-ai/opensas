/* BUG-macrosinglequote — a single quote masks `&` in a %LET value, as in a
   SAS statement: %let q2='AT&t'; stores 'AT&t' unresolved (SYMGET returns it
   as stored). Referenced inside a "..." string, where single quotes are
   ordinary characters, the stored reference resolves with the value t has
   at that time. */
%let t=RESOLVED;
%let q2='AT&t';
data _null_;
  a = "&q2";
  b = symget('q2');
  put a= / b=;
run;
%let t=CHANGED;
data _null_;
  c = "&q2";  /* resolves now: the stored text is 'AT&t' */
  put c=;
run;
