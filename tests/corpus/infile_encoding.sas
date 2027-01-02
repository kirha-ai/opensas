/* FEAT-encodingopt (GH#142): ENCODING= on INFILE, FILE and FILENAME. The
   session encoding is UTF-8 (D-038). Every expected value below is what real
   SAS 9.4M9 (9.04.01M9P060525, Linux x64, UTF-8 session) gave for files with
   the same bytes (probe runs 2026-12-31):
     A  the ticket's repro: E9 read under encoding="wlatin1" is C3A9.
     B  the bytes 80 81 85 8D 93 9D A4 E9 41 under wlatin1, latin1 (bare word),
        "CP1252", "iso-8859-1", 'Windows-1252', 1252, "L1": length 20,
        E282AC C281 E280A6 C28D E2809C C29D C2A4 C3A9 41 every time. SAS's
        LATIN1 is Windows-1252 in 80..9F, not ISO-8859-1.
     C  E9 E9 'abcdef' / 'xy' under wlatin1: LENGTH= 10, `@1 $char3.` C3A9C3,
        `@4 $char2.` A961, COLUMN= 4 then 6 (3 and 3 on 'xy'), LRECL=3 keeps
        C3A9C3; counts are bytes of the converted record.
     D  a UTF-8 byte order mark is dropped under encoding="utf-8": 6BC3A9, 6D.
     E  encoding="utf-8" (also utf8, "UTF8", 'Utf-8') changes nothing: bytes
        that are not UTF-8 reach INPUT as they are, lengths 3 3 3 5 3 2 3 4 3.
     F  FILENAME ENCODING= reaches INFILE (E282AC...); when both give one the
        INFILE statement's wins (a fileref declared wlatin1 over a file with a
        UTF-8 mark reads 6BE9, 6D under `infile ref encoding="utf-8"`).
     G  CRLF records and FIRSTOBS=2: C3A92020 n=2.
     H  FILE encoding="wlatin1": 'C3A9'x 'E282AC'x 'z' is written E9 80 7A;
        `put 'C3A9C3A9C3A9'x 'ab' @7 'Q' +1 'R'` is written E9E9E9516252
        (columns count UTF-8 bytes); encoding="latin1" writes the euro sign as
        80; encoding="utf-8" writes C3A97A with NO byte order mark.
     I  FILENAME TEMP ENCODING="wlatin1": FILE writes E97A, INFILE through the
        same fileref reads C3A97A; `file ref encoding="utf-8"` over a wlatin1
        fileref writes C3A97A (the FILE statement's wins).
     J  the generator's step (GH#137) that joins quoted cells split over
        lines, ENCODING= given through a macro variable: h1,h2 / 1,"ab cd" /
        2,"é".
   Hex is printed from fixed-length variables at exactly twice their length,
   so a trailing 20 is a blank of the variable, as on SAS. */
title 'A: wlatin1 to the session encoding';
data _null_; file print; infile "tests/corpus/includes/enc_wl.csv" dsd encoding="wlatin1";
  input s $ n; h=put(s,$hex8.); put "wlatin1: " h= n=; run;

title 'B: 80..9F, every accepted spelling';
%macro rd(enc);
data _null_; file print; infile "tests/corpus/includes/enc_hi.txt" encoding=&enc truncover;
  input s $char30.; l=lengthn(s); h=put(trim(s),$hex40.); put l= h=; run;
%mend;
%rd("wlatin1")
%rd(latin1)
%rd("CP1252")
%rd("iso-8859-1")
%rd('Windows-1252')
%rd(1252)
%rd("L1")

title 'C: counts are bytes of the converted record';
data _null_; file print; infile "tests/corpus/includes/enc_cnt.txt" encoding="wlatin1" length=len column=col truncover;
  input @1 a $char3. @; put "CNT1: " a=$hex6. len= col=;
  input @4 b $char2.; l2=length(_infile_); put "CNT2: " b=$hex4. l2= len= col=; run;
data _null_; file print; infile "tests/corpus/includes/enc_cnt.txt" encoding="wlatin1" lrecl=3 truncover;
  input s $char10.; put "LRECL3: " s=$hex20.; run;

title 'D: utf-8 and a byte order mark';
data _null_; file print; infile "tests/corpus/includes/enc_bom_u8.txt" encoding="utf-8" truncover;
  input s $char5.; h=put(s,$hex10.); put h=; run;

title 'E: utf-8 is a pass-through';
%macro u8(enc);
data _null_; file print; infile "tests/corpus/includes/enc_bad_u8.txt" encoding=&enc length=len;
  length v $6; input; v=_infile_; ih=put(v,$hex12.); put _n_= len= ih= _error_=; run;
%mend;
%u8("utf-8")
%u8(utf8)
%u8("UTF8")
%u8('Utf-8')

title 'F: FILENAME ENCODING=, and the INFILE statement wins';
filename f1 "tests/corpus/includes/enc_hi.txt" encoding="wlatin1";
data _null_; file print; infile f1 truncover; input s $char30.; h=put(trim(s),$hex40.); put h=; run;
filename f6 "tests/corpus/includes/enc_hi.txt" encoding=wlatin1;
data _null_; file print; infile f6 truncover; input s $char30.; h=put(trim(s),$hex40.); put h=; run;
filename fb "tests/corpus/includes/enc_bom_wl.txt" encoding="wlatin1";
data _null_; file print; infile fb encoding="utf-8" truncover; input s $char5.; h=put(s,$hex10.); put h=; run;

title 'G: CRLF and FIRSTOBS=';
data _null_; file print; infile "tests/corpus/includes/enc_crlf.csv" dsd encoding="wlatin1" firstobs=2 truncover;
  input s $ n; put "CRLF: " s=$hex8. n=; run;

title 'H: FILE ENCODING=';
%macro wr(enc, lit);
filename o temp;
data _null_; file o encoding=&enc; put &lit; run;
data _null_; file print; infile o; length v $8; input; v=_infile_; h=put(v,$hex16.); put h=; run;
%mend;
%wr("wlatin1", 'C3A9'x 'E282AC'x 'z')
%wr("wlatin1", 'C3A9C3A9C3A9'x 'ab' @7 'Q' +1 'R')
%wr("latin1", 'a' 'E282AC'x 'z')
%wr("utf-8", 'C3A9'x 'z')

title 'I: FILENAME TEMP ENCODING=, and the FILE statement wins';
filename f3 temp encoding="wlatin1";
data _null_; file f3; put 'C3A9'x 'z'; run;
filename raw "%sysfunc(pathname(f3))";
data _null_; file print; infile raw; length v $4; input; v=_infile_; h=put(v,$hex8.); put "raw: " h=; run;
data _null_; file print; infile f3; length v $4; input; v=_infile_; h=put(v,$hex8.); put "f3: " h=; run;
data _null_; file f3 encoding="utf-8"; put 'C3A9'x 'z'; run;
data _null_; file print; infile raw; length v $4; input; v=_infile_; h=put(v,$hex8.); put "raw: " h=; run;

title 'J: joining quoted cells split over lines';
%let file_encoding = encoding="utf-8";
filename rows temp;
data _null_;
    infile "tests/corpus/includes/enc_cells.csv" truncover lrecl=32767 &file_encoding.;
    file rows lrecl=32767 encoding="utf-8";
    input;
    put _infile_ @;
    quotes + countc(_infile_, '"');
    if mod(quotes, 2) = 0 then put;
    else put ' ' @;
run;
data _null_; file print; infile rows lrecl=32767 &file_encoding. firstobs=2 dsd delimiter=',' truncover;
  length a b $6; input a $ b $; hb=put(b,$hex12.); put a= hb=; run;
data _null_; file print; infile rows; length v $10; input; v=_infile_; h=put(v,$hex20.); put h=; run;
