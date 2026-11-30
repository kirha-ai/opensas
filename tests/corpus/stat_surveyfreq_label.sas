/* expect-rc: 1
   STAT-SURVEYFREQ-001: the LABEL statement inside PROC SURVEYFREQ. The step's
   labels replace data set labels (the last LABEL statement wins) and show in
   VARHEADER=LABEL/NAMELABEL headers and table titles (a long label, with or
   without blanks, widens its unformatted column) and in the BY line, where a
   data set label shows too; with the default VARHEADER=NAME the listing is
   unchanged; a label for an unknown variable is a WARNING (exit 1).
   Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of this program
   (2026-11-29). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data survey;
do state=1 to 2;
do school=1 to 4;
do id=1 to 6;
response=1+mod(id+school,3);
schooltype=1+mod(school,2);
samplingweight=2+state+school/10;
output;
end;
end;
end;
run;
data lab; set survey; label schooltype='DS Type' response='DS Resp'; run;
data survey2; set survey; label state='DS State'; run;
title 'SF1 default'; proc surveyfreq data=survey; label schooltype='Type of School' response='Resp'; cluster school; weight samplingweight; tables schooltype*response / row; run;
title 'SF2 varheader label'; proc surveyfreq data=survey varheader=label; label schooltype='TypeSch' response='Resp'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF3 by label'; proc surveyfreq data=survey; by state; label state='State Code' school='Sch' samplingweight='Wt'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF4 long label'; proc surveyfreq data=survey varheader=label; label schooltype='Typeofschoolverylonglabel' response='A long label with blanks'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF5 override namelabel'; proc surveyfreq data=lab varheader=namelabel; label schooltype='Override'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF6 override default'; proc surveyfreq data=lab; label response='Override R'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF7 label unknown var'; proc surveyfreq data=survey; label nosuch='x'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF8 varheader label 2 labels'; proc surveyfreq data=lab varheader=label; label schooltype='S1'; label schooltype='S2'; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF9 ds label on by'; proc surveyfreq data=survey2; by state; cluster school; weight samplingweight; tables schooltype*response; run;
title 'SF11 label stmt replaces ds label on by'; proc surveyfreq data=survey2; by state; label state='Stmt State'; cluster school; weight samplingweight; tables schooltype*response; run;
