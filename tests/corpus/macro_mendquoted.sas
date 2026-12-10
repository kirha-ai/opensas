/* GAP-macromisc — the %MACRO compiler pairs quotes while it looks for
   %MEND: a %mend inside a '...' or "..." literal or a comment is text.
   A keyword parameter default may hold a macro call. */
%macro m1; data _null_; s = "x '%mend' y"; put s; run; %mend;
%macro m2; data _null_; s = 'x "%mend" y'; put s; run; %mend;
%macro m3; data _null_; /* %mend */ s = 'm3 ran'; put s; run; %mend /* c */ ;
%m1
%m2
%m3
%macro mk(p=%str(abc), q='a,b');
  data _null_; s = "[&p] [&q]"; put s; run;
%mend;
%mk()
%mk(p=x)
