/* FEAT-filenamezip (GH#139): FCOPY — a ZIP member out to a DISK or TEMP
   fileref, and DISK to DISK. It copies RECORDS. Every expected value is what
   real SAS 9.4M9 (9.04.01M9P060525, Linux x64, UTF-8 session; sasrun
   2026-12-31) gave for the same archive and calls; its hex dumps of the
   copies are pinned byte for byte in src/extfiles.zig's test, the records
   here:
     A  a.csv → TEMP: rc=0, SYSMSG blank, three records.
     B  a CRLF member is written with LF: each record of the copy is length 3.
     C  a member without a final line end gains one; an empty member and a
        directory entry make an empty file (rc=0, no records).
     D  a member's UTF-8 byte order mark is copied; the DISK INFILE on the
        copy then drops it (a=6B…), where INFILE on the member itself keeps
        it (zip_infile.sas E). This is why a generated program extracts first.
     E  LRECL=3 on the source: rc=-7440230, the records are cut (fir, las) and
        SYSMSG counts "2 records were truncated when the FCOPY function read
        from fileref SRC. 0 records … wrote to fileref DST."; LRECL=3 on the
        target: the same copy, counted on the write side. A 40000-byte record
        is cut at the default 32767 (rc=-7440230) and copied whole when both
        filerefs carry LRECL=50000.
     F  DISK to DISK: CR dropped, the source's byte order mark dropped, the
        last record gains its line end, trailing blanks kept; an existing
        target is replaced.
     G  failures, none of which writes to the log: an unassigned target or
        source 20004 (the source is named when both are), a ZIP fileref
        without MEMBER= 20029, an archive that does not exist 10005, a file
        that is not a ZIP 10005, a DISK source that does not exist 20006, a
        directory as source 20002, a target in a directory that does not
        exist 20006.
     H  %SYSFUNC(FCOPY()) copies too (rc 0).
   The missing-member failure writes an ERROR to the log: rc_zip_fcopy_member.sas.
   SAS prints absolute paths in its messages; opensas the path as given. */
filename z zip "tests/corpus/includes/zip_main.zip";
filename dst temp;
%macro cp1(member, label, srcopt, dstopt);
  filename src zip "tests/corpus/includes/zip_main.zip" member="&member" &srcopt;
  filename dst temp &dstopt;
  data _null_; file print; length msg $80; rc = fcopy('src', 'dst'); msg = sysmsg(); put "&label " rc= msg=; run;
  data _null_; file print; infile dst length=l; input; put l= _infile_; run;
%mend;

title 'A: a member to TEMP';
%cp1(a.csv, a.csv)
title 'B: CRLF member';
%cp1(crlf.csv, crlf.csv)
title 'C: no final line end; empty; directory entry';
%cp1(nonl.txt, nonl.txt)
%cp1(empty.txt, empty.txt)
%cp1(meta/, meta/)
title 'D: byte order mark';
%cp1(bom.csv, bom.csv)
data _null_; file print; infile dst dsd; input a :$20. b :$20.; h = put(a, $hex8.); put h= b=; run;
title 'E: LRECL';
%cp1(nonl.txt, source lrecl=3, %str(lrecl=3))
%cp1(nonl.txt, target lrecl=3, , %str(lrecl=3))
filename src zip "tests/corpus/includes/zip_edge.zip" member="long.txt";
filename dst temp;
data _null_; file print; length msg $60; rc = fcopy('src', 'dst'); msg = sysmsg(); put 'long, default ' rc= msg=; run;
data _null_; file print; infile dst lrecl=100000 length=l; input @1 c $char1.; put _n_= l=; run;
filename src zip "tests/corpus/includes/zip_edge.zip" member="long.txt" lrecl=50000;
filename dst temp lrecl=50000;
data _null_; file print; rc = fcopy('src', 'dst'); put 'long, lrecl=50000 ' rc=; run;
data _null_; file print; infile dst lrecl=100000 length=l; input @1 c $char1.; put _n_= l=; run;

title 'F: DISK to DISK';
filename d1 temp;
filename d2 temp;
data _null_; file d1; put 'EFBBBF'x 'k,n' '0D'x; put 'ab   ' '0D'x; put 'last'; run;
data _null_; file print; rc = fcopy('d1', 'd2'); put rc=; run;
data _null_; file print; infile d2 length=l truncover; input rec $char6.; h = put(rec, $hex12.); put l= h=; run;
data _null_; file d1; put 'new'; run;
data _null_; file print; rc = fcopy('d1', 'd2'); put 'replace ' rc=; run;
data _null_; file print; infile d2; input; put _infile_; run;

title 'G: failures';
filename src zip "tests/corpus/includes/zip_main.zip" member="a.csv";
filename zx zip "tests/corpus/includes/no_such_archive.zip" member="a.csv";
filename zn zip "tests/corpus/includes/zip_notzip.zip" member="a.csv";
filename nf "tests/corpus/includes/zip_dir/no_such_file.txt";
filename dd "tests/corpus/includes/zip_dir";
filename bad "tests/corpus/includes/zip_dir/no_such_dir/x.out";
data _null_;
  file print;
  length msg $200;
  rc = fcopy('src', 'nodst'); msg = sysmsg(); put 'unassigned target ' rc= msg=;
  rc = fcopy('nosrc', 'dst'); msg = sysmsg(); put 'unassigned source ' rc= msg=;
  rc = fcopy('nope1', 'nope2'); msg = sysmsg(); put 'both unassigned ' rc= msg=;
  rc = fcopy('z', 'dst'); msg = sysmsg(); put 'no MEMBER= ' rc= msg=;
  rc = fcopy('zx', 'dst'); msg = sysmsg(); m1 = substr(msg, 1, 50); m2 = substr(msg, 51); put 'no archive ' rc= / m1= / m2=;
  rc = fcopy('zn', 'dst'); msg = sysmsg(); m1 = substr(msg, 1, 50); m2 = substr(msg, 51); put 'not a zip ' rc= / m1= / m2=;
  rc = fcopy('nf', 'dst'); msg = sysmsg(); put 'no source file ' rc= msg=;
  rc = fcopy('dd', 'dst'); msg = sysmsg(); put 'source is a directory ' rc= msg=;
  rc = fcopy('src', 'bad'); msg = sysmsg(); put 'target directory missing ' rc= / msg=;
  put _error_=;
run;

title 'H: %SYSFUNC';
filename dst temp;
%let rc = %sysfunc(fcopy(src, dst));
data _null_; file print; infile dst end=e; input; if e then put "rc=&rc records=" _n_; run;
