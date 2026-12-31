/* FEAT-filenamezip (GH#139): INFILE on a member of a FILENAME ZIP fileref.
   The archive is tests/corpus/includes/zip_main.zip (invented data; members
   in this order: z_last.txt, a.csv, meta/, meta/b.txt, deep/er/c.csv,
   "my file.txt", empty.txt, bom.csv, crlf.csv, nonl.txt, Upper.CSV,
   metadata.txt; a.csv, deep/er/c.csv, bom.csv and nonl.txt are deflated, the
   rest stored). Every expected value is what real SAS 9.4M9
   (9.04.01M9P060525, Linux x64, UTF-8 session; sasrun 2026-12-31) printed for
   the same archive and the same statements:
     A  z(a.csv): x,y / 1,2 / 3,4.
     B  a fileref with MEMBER= and a bare `infile zm;` reads that member.
     C  a nested path, a quoted name with a blank, the same name unquoted.
     D  `ref(member)` wins over the fileref's MEMBER=: zm(z_last.txt) is zed.
     E  a leading UTF-8 byte order mark is DATA in a ZIP member (unlike a DISK
        file): a=EFBBBF6B…, and the other records are untouched.
     F  the ordinary INFILE options: DSD FIRSTOBS=2 END= LENGTH= COLUMN= give
        one/1 e=0 l=5 c=7 and two/2 e=1 l=5 c=7.
     G  a CRLF member reads without the CR: length 3 each.
     H  a last record without a line end is read: first 5, last-no-newline 15,
        END= 1 on it.
     I  an empty member and a directory entry have no records.
     J  LRECL: a 40000-byte record reads 32767 by default (the step's log has
        "One or more lines were truncated."), 40000 under lrecl=50000; the
        fileref's own LRECL=2 reads `x,` from `x,y`.
     K  FIRSTOBS= and OBS= together, TRUNCOVER with DLM=. */
filename z zip "tests/corpus/includes/zip_main.zip";
filename zm zip "tests/corpus/includes/zip_main.zip" member="a.csv";
filename zl zip "tests/corpus/includes/zip_edge.zip";
filename z2 zip "tests/corpus/includes/zip_main.zip" lrecl=2 recfm=v;

title 'A: ref(member)';
data _null_; file print; infile z(a.csv); input; put _infile_; run;
title 'B: MEMBER=';
data _null_; file print; infile zm; input; put _infile_; run;
title 'C: nested, quoted, unquoted with a blank';
data _null_; file print; infile z(meta/b.txt); input; put _infile_; run;
data _null_; file print; infile z(deep/er/c.csv) dsd firstobs=2; input k :$8. v; put k= v=; run;
data _null_; file print; infile z("my file.txt"); input; put _infile_; run;
data _null_; file print; infile z(my file.txt); input; put _infile_; run;
data _null_; file print; infile z('Upper.CSV'); input; put _infile_; run;
title 'D: ref(member) wins over MEMBER=';
data _null_; file print; infile zm(z_last.txt); input; put _infile_; run;
title 'E: a byte order mark in a member is data';
data _null_; file print; infile z(bom.csv) dsd; input a :$20. b :$20.; h = put(a, $hex12.); put h= b=; run;
title 'F: DSD FIRSTOBS= END= LENGTH= COLUMN=';
data _null_; file print; infile z(bom.csv) dsd firstobs=2 end=e length=l column=c; input a :$20. b; put a= b= e= l= c=; run;
title 'G: CRLF member';
data _null_; file print; infile z(crlf.csv) length=l; input; il = lengthn(_infile_); put l= il= _infile_; run;
title 'H: no final line end';
data _null_; file print; infile z(nonl.txt) length=l end=e; input; put l= e= _infile_; run;
title 'I: empty member, directory entry';
data _null_; file print; infile z(empty.txt); input; put 'not reached ' _infile_; run;
data _null_; file print; infile z(meta/); input; put 'not reached ' _infile_; run;
data _null_; file print; n = 0; put 'no records in either'; run;
title 'J: LRECL';
data _null_; file print; infile zl(long.txt) length=l; input @1 c $char1.; put _n_= l=; run;
data _null_; file print; infile zl(long.txt) length=l lrecl=50000; input @1 c $char1.; put _n_= l=; run;
data _null_; file print; infile z2(a.csv); input; put _infile_; run;
title 'K: FIRSTOBS= OBS=, DLM= TRUNCOVER';
data _null_; file print; infile z(a.csv) firstobs=2 obs=2 dlm=',' truncover; input p q r; put p= q= r=; run;
