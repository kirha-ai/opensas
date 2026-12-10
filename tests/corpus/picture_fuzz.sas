/* BUG-picturefuzz: a PICTURE takes the integer part of its scaled value with
   a fixed absolute fuzz of 1E-7 (after MULT=, explicit or implicit; also
   under ROUND), independent of the format's FUZZ= option. Touching ranges
   (`1-5` and `5-8`) are legal in VALUE, PICTURE and CNTLIN= formats: the
   shared endpoint belongs to the earlier range in sorted order and the later
   range's start becomes exclusive (CNTLOUT= SEXCL='Y'). Expected values from
   SAS 9.4. */
proc format;
  picture pq low-high='9.99';
  picture pz (fuzz=0) low-high='9.99';
  picture pi low-high='999999999999';
  picture pr (round) low-high='999999999999';
  picture pm low-high='999999' (mult=0.001);
  picture pp 1-5='9.9' 5-9='99.99';
  value va 5-8='B' 1-5='A';
  value vt 1-3='A' 3-5='B' 5-7='C' 7-9='D' 9-11='E';
  value vk 1-3='A' 3='B' 3-7='C';
  value vs 5='S' 5-8='R';
run;
data _null_;
  array d[6] _temporary_ (1e-6 1e-9 1e-10 1e-12 1e-13 0);
  do i = 1 to 6;
    x = 0.3 - d[i];
    put 'pq ' i= x pq. +1 x pz.;
  end;
  a = 7 - 1e-7;     b = 7 - 1.05e-7;   c = 123456789 - 1e-7;
  put 'pi ' a pi. +1 b pi. +1 c pi.;
  e = 0.5 - 1e-7;   f = 0.5 - 2e-7;
  put 'pr ' e pr. +1 f pr.;
  g = 7000 - 1e-4;  h = 7000 - 2e-4;
  put 'pm ' g pm. +1 h pm.;
  x = 5; put 'pp ' x pp.;
  x = 5; put 'va ' x va.;
  do x = 3 - 1e-13, 3, 3 + 1e-13, 5 - 1e-13, 5, 5 + 1e-13, 7, 9;
    put 'vt ' x best16. +1 x vt.;
  end;
  do x = 3, 3 + 1e-13, 3 - 1e-13;
    put 'vk ' x best16. +1 x vk.;
  end;
  x = 5; put 'vs ' x vs.;
run;
data ctl;
  length fmtname $8 type $1 start end label $10;
  fmtname = 'cnt'; type = 'N';
  start = '5'; end = '8'; label = 'B'; output;
  start = '1'; end = '5'; label = 'A'; output;
  start = '8'; end = '9'; label = 'C'; output;
run;
proc format cntlin=ctl cntlout=out; select cnt vt; run;
data _null_;
  set out;
  put 'cntlout ' fmtname start end sexcl eexcl label;
run;
data _null_;
  do x = 5, 8; put 'cnt ' x x cnt.; end;
run;
