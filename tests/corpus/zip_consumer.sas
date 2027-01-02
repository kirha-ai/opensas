/* FEAT-filenamezip (GH#139, consumer of GH#137): the shape a generated
   "download a ZIP, read the CSV inside" program has, unchanged — list the
   members with DOPEN/DNUM/DREAD/DCLOSE, pick one with PROC SQL, copy it out
   to a TEMP fileref with FCOPY, read the copy with a plain INFILE.

   The archive (invented data, tests/corpus/includes/zip_consumer.zip) holds
   metadata.txt (stored) and readings.csv (deflate), and readings.csv starts
   with a UTF-8 byte order mark. Real SAS 9.4M9 (9.04.01M9P060525, Linux x64,
   UTF-8 session; sasrun 2026-12-31) on the same archive:
     - WORK._MEMBERS is metadata.txt, readings.csv (archive order);
     - &member resolves to readings.csv;
     - WORK.D is north 10 / south 20 / east 30: FCOPY copies the mark, and the
       DISK INFILE on the copy drops it, so FIRSTOBS=2 skips the header and
       no value carries the mark. */
filename zipin zip "tests/corpus/includes/zip_consumer.zip";

data work._members;
    length member $500;
    fid = dopen('zipin');
    do i = 1 to dnum(fid);
        member = dread(fid, i);
        output;
    end;
    rc = dclose(fid);
    keep member;
run;

%let member = ;
proc sql noprint outobs=1;
    select member into :member trimmed from work._members
    where lowcase(scan(member, -1, '.')) in ('csv', 'txt') and index(lowcase(member), 'metadata') = 0;
quit;

filename zipin clear;
filename zipmem zip "tests/corpus/includes/zip_consumer.zip" member="&member.";
filename raw_csv temp;
data _null_;
    if fcopy('zipmem', 'raw_csv') ne 0 then do;
        put 'ERROR: could not extract ' "&member.";
        abort cancel;
    end;
run;
filename zipmem clear;

data work.d;
    infile raw_csv dsd delimiter=',' truncover lrecl=32767 firstobs=2;
    input a :$20. b;
run;
filename raw_csv clear;

title 'members';
proc print data=work._members; run;
title "read from &member.";
proc print data=work.d; run;
data _null_; file print; set work.d; h = put(a, $hex10.); put a= h= b=; run;
