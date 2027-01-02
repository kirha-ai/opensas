/* FEAT-encodingopt (GH#142): FILE ENCODING= and a character the target
   encoding cannot hold. Real SAS 9.4M9 (UTF-8 session, probe run 2026-12-31):
   `put 'a' 'E697A5'x 'z';` (U+65E5) under encoding="wlatin1" writes 61 1A 7A,
   and `put 'a' 'C280'x 'C281'x 'C285'x 'C28D'x 'C29D'x 'z';` writes
   61 1A 81 1A 8D 9D 7A (U+0081, U+008D and U+009D have a byte in SAS's
   WLATIN1; U+0080 and U+0085 do not). Bytes that are not UTF-8 are written
   as one 1A per malformed group: 'a' 'E9'x 'z' is 61 1A 7A. Each step logs
   "WARNING: A character that could not be transcoded was encountered." and
   runs on; opensas exits 1 on it because the file lost data.
   expect-rc: 1 */
%macro wr(lit);
filename o temp;
data _null_; file o encoding="wlatin1"; put &lit; run;
data _null_; file print; infile o; length v $8; input; v=_infile_; h=put(v,$hex16.); put h=; run;
%mend;
%wr('a' 'E697A5'x 'z')
%wr('a' 'C280'x 'C281'x 'C285'x 'C28D'x 'C29D'x 'z')
%wr('a' 'E9'x 'z')
