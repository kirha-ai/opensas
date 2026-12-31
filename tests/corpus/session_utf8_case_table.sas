/* FEAT-sessionutf8 (GH#147, D-038): the whole case table against real SAS.
   UPCASE, LOWCASE and PROPCASE run over the blocks that hold every code
   point SAS 9.4 M9 changes: U+0080..2DFF, U+A640..ABFF, U+FF00..118FF and
   U+1E900..1E9FF. (A scan of all of U+0080..U+10FFFF on SAS gives the same
   three counts and checksums, so nothing outside these blocks changes.) For
   each function the step counts the code points whose result differs from
   the input and folds the result bytes into a checksum. The expected lines
   are the output of this program on SAS 9.4 M9 (UTF-8 session, Linux). */
data _null_;
  length s u l p $8;
  nu = 0; nl = 0; np = 0; hu = 0; hl = 0; hp = 0;
  do cp = 128 to 11775, 42560 to 44031, 65280 to 71935, 125184 to 125439;
    if cp < 2048 then s = byte(192 + int(cp / 64)) || byte(128 + mod(cp, 64));
    else if cp < 65536 then s = byte(224 + int(cp / 4096)) || byte(128 + mod(int(cp / 64), 64)) || byte(128 + mod(cp, 64));
    else s = byte(240 + int(cp / 262144)) || byte(128 + mod(int(cp / 4096), 64)) || byte(128 + mod(int(cp / 64), 64)) || byte(128 + mod(cp, 64));
    u = upcase(s); l = lowcase(s); p = propcase(s);
    if u ne s then do;
      nu + 1;
      hu = mod(hu + cp * (rank(char(u, 1)) + 3 * rank(char(u, 2)) + 7 * rank(char(u, 3)) + 11 * rank(char(u, 4))), 1000000007);
    end;
    if l ne s then do;
      nl + 1;
      hl = mod(hl + cp * (rank(char(l, 1)) + 3 * rank(char(l, 2)) + 7 * rank(char(l, 3)) + 11 * rank(char(l, 4))), 1000000007);
    end;
    if p ne s then do;
      np + 1;
      hp = mod(hp + cp * (rank(char(p, 1)) + 3 * rank(char(p, 2)) + 7 * rank(char(p, 3)) + 11 * rank(char(p, 4))), 1000000007);
    end;
  end;
  put 'upcase   ' nu= hu=;
  put 'lowcase  ' nl= hl=;
  put 'propcase ' np= hp=;
run;
