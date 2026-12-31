/* GH#123: the first SCORE OUT= replaces the DATA= input; the second SCORE
   must still be able to score from that original input. */
data train;
  do i=1 to 40;
    x=i/10; y=(mod(i,2)=0); output;
  end;
run;
data incoming; do i=1 to 3; x=i/10; output; end; run;
proc logistic data=train; model y(event='1')=x;
  score out=train; score data=incoming out=s4;
run;
proc print data=s4 noobs; run;
