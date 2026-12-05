/* GAP-comparemore: &SYSINFO for BY groups found only in the comparison data
   set. Every line below is what SAS 9.4 writes for this program. SAS reads the
   comparison data set only as far as the base BY groups lead it: a group it
   passes over on the way to a later base group sets no bit, and groups left
   after the base set 512 and 128 only when the last base group was matched or
   the base is empty. The part of the comparison data set that is never read may
   be out of order. */
%macro cmp(tag, b, c, by=by x);
data bb; do x=&b; if x ne . then do; y=x*10; output; end; end; run;
data cc; do x=&c; if x ne . then do; y=x*10; output; end; end; run;
proc compare base=bb compare=cc out=_o outall noprint; &by; run;
%let s=&sysinfo;
data _null_; put "S &tag &s"; run;
data _null_; set _o; put "R &tag " _type_ _obs_ x= y=; run;
%mend;
%cmp(first,     %str(2,3),   %str(1,2,3))
%cmp(middle,    %str(1,3),   %str(1,2,3))
%cmp(left,      %str(1,2),   %str(1,2,3))
%cmp(both,      2,           %str(1,2,3,4))
%cmp(mixed,     %str(1,3,5), %str(1,4,5,6))
%cmp(unmatched, %str(1,2),   %str(1,3,4))
%cmp(after,     %str(7,8),   %str(1,2,3))
%cmp(nobase,    .,           %str(1,2))
%cmp(extraobs,  %str(1,3),   %str(1,1,2))
%cmp(desc,      %str(3,1),   %str(4,3,2,1), by=by descending x)
%cmp(unread1,   %str(1,2),   %str(1,3,2))
%cmp(unread2,   1,           %str(1,3,2))
