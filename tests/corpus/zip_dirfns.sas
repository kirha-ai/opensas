/* FEAT-filenamezip (GH#139): DOPEN, DNUM, DREAD and DCLOSE.
   Every expected value is what real SAS 9.4M9 (9.04.01M9P060525, Linux x64,
   UTF-8 session; sasrun 2026-12-31) printed for the same archive
   (tests/corpus/includes/zip_main.zip) and the same calls:
     A  a ZIP fileref: fid=1 n=12, the members in ARCHIVE order, a directory
        entry (`meta/`) and a name with a blank included; rc=0.
     B  DREAD positions: 0, a missing value and 0.6 are blank with _ERROR_=1;
        n+1 is blank with _ERROR_=0; a fraction rounds UP (1.5 → member 2,
        2.4 → member 3). A variable DREAD creates is $200.
     C  ids: a second DOPEN is id 2; after DCLOSE the id is invalid (DNUM
        missing, DREAD blank, a second DCLOSE 70021); DCLOSE of an id that
        was never open, of a missing value and of 0 is 70021 and leaves
        _ERROR_ at 0; a failed DREAD blanks its target (no "keep").
     D  a directory opened in a DATA step is closed when the step ends: the
        next step's DNUM of that id is missing and a new DOPEN is id 1 again.
     E  DOPEN failures are 0 with the reason in SYSMSG(): an unassigned
        fileref, an archive that does not exist, a file that is not a ZIP.
        A fileref name is case-insensitive, trailing blanks are padding, a
        leading blank makes it another name. MEMBER= does not narrow the list.
        An empty archive opens with DNUM 0.
     F  %SYSFUNC: the same list. %SYSFUNC ids are a set of their own: with
        macro id 1 open (12 members), a DATA step's DOPEN of the empty archive
        is ALSO id 1 and `dnum(1)` in the step is 0, the step's directory;
        the macro's id 1 still answers 12 after the step, until its DCLOSE.
     G  a DISK directory fileref (SAS, a directory holding zz.txt aa.txt
        Mm.txt .hid and a subdirectory sub): DNUM 4 — the dot-file is not a
        member, the subdirectory is. SAS returns them in file-system order
        (zz.txt aa.txt Mm.txt sub on that host); opensas sorts by byte value,
        so the ORDER here is opensas's own and the set is SAS's. A path that
        does not exist, and a plain file, are 0 with the reason in SYSMSG().
   SAS prints absolute paths in its messages; opensas the path as the
   FILENAME statement gave it. */
filename z zip "tests/corpus/includes/zip_main.zip";
filename zm zip "tests/corpus/includes/zip_main.zip" member="a.csv";
filename ze zip "tests/corpus/includes/zip_empty.zip";
filename zn zip "tests/corpus/includes/zip_notzip.zip";
filename zx zip "tests/corpus/includes/no_such_archive.zip";
filename dd "tests/corpus/includes/zip_dir";
filename nd "tests/corpus/includes/zip_dir/no_such_dir";
filename pf "tests/corpus/includes/zip_dir/aa.txt";

title 'A: member list of a ZIP fileref';
data m;
  file print;
  length member $200;
  fid = dopen('z');
  n = dnum(fid);
  put fid= n=;
  do i = 1 to n;
    member = dread(fid, i);
    put i= member= $quote.;
    output;
  end;
  rc = dclose(fid);
  put rc=;
run;

title 'B: DREAD positions';
data _null_;
  file print;
  f = dopen('z');
  x0 = dread(f, 0); e0 = _error_; _error_ = 0;
  xm = dread(f, .); em = _error_; _error_ = 0;
  x6 = dread(f, 0.6); e6 = _error_; _error_ = 0;
  xn = dread(f, 13); en = _error_;
  x15 = dread(f, 1.5); x24 = dread(f, 2.4); x26 = dread(f, 2.6); x124 = dread(f, 12.4);
  l = vlength(x15);
  put x0= e0= / xm= em= / x6= e6= / xn= en= / x15= x24= x26= x124= / l=;
  rc = dclose(f);
run;

title 'C: ids';
data _null_;
  file print;
  length keep $20;
  f1 = dopen('z'); f2 = dopen('z'); n2 = dnum(f2);
  put f1= f2= n2=;
  rc = dclose(f1);
  na = dnum(f1); ea = _error_; _error_ = 0;
  ra = dread(f1, 1); eb = _error_; _error_ = 0;
  rc2 = dclose(f1);
  put rc= na= ea= ra= eb= rc2=;
  b3 = dclose(99); b5 = dclose(.); b6 = dclose(0); ec = _error_;
  put b3= b5= b6= ec=;
  keep = 'keep'; keep = dread(f2, 99); put keep=;
  f3 = dopen('z'); put 'lowest free id: ' f3=;
  rc = dclose(f2); rc = dclose(f3);
run;

title 'D: a step''s handle closes with the step';
data _null_; file print; fid = dopen('z'); call symputx('kept', fid); put 'opened ' fid=; run;
data _null_; file print; n = dnum(&kept); _error_ = 0; f = dopen('z'); rc = dclose(&kept); put n= f= rc=; run;

title 'E: DOPEN failures and name forms';
data _null_;
  file print;
  length m $200;
  f = dopen('undefd'); m = sysmsg(); put 'unassigned ' f= m=;
  f = dopen('zx'); m = sysmsg(); put 'no archive ' f= m=;
  f = dopen('zn'); m = sysmsg(); m1 = substr(m, 1, 50); m2 = substr(m, 51); put 'not a zip ' f= / m1= / m2=;
  f1 = dopen('z  '); f2 = dopen('Z'); f3 = dopen(' z'); put f1= f2= f3=;
  rc = dclose(f1); rc = dclose(f2);
  f = dopen('zm'); n = dnum(f); put 'MEMBER= fileref ' f= n=; rc = dclose(f);
  f = dopen('ze'); n = dnum(f); put 'empty archive ' f= n=; rc = dclose(f);
  put _error_=;
run;

title 'F: %SYSFUNC';
%macro lst;
  %local d n i all;
  %let d = %sysfunc(dopen(z));
  %let n = %sysfunc(dnum(&d));
  %do i = 1 %to &n;
    %let all = &all[%sysfunc(dread(&d, &i))];
  %end;
  %let rc = %sysfunc(dclose(&d));
  data _null_; file print; put "d=&d n=&n rc=&rc"; put "&all"; run;
%mend;
%lst
%let d = %sysfunc(dopen(z));
data _null_; file print; f = dopen('ze'); n = dnum(&d); put "step id while macro id &d is open: " f= n=; run;
%let after = %sysfunc(dnum(&d));
%let rc = %sysfunc(dclose(&d));
%let again = %sysfunc(dclose(&d));
data _null_; file print; put "macro handle &d after the step: n=&after rc=&rc again=&again"; run;

title 'G: a DISK directory';
data _null_;
  file print;
  length m $200;
  f = dopen('dd'); n = dnum(f); put f= n=;
  do i = 1 to n; m = dread(f, i); put i= m=; end;
  rc = dclose(f); put rc=;
  f = dopen('nd'); m = sysmsg(); put 'no such directory ' f= m=;
  f = dopen('pf'); m = sysmsg(); put 'a plain file ' f= m=;
run;
