data _null_; put "in inc"; abort cancel; run;
%put inc_after - must not run;
