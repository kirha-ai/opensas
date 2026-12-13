/* SCAN / COUNTW / CALL SCAN modifiers q, r, b, m, h and SCANQ (GH#93). */
data _null_;
  length t $20;
  t = scan('a,"b,c",d', 2, ",", "q");    put "q      [" t +(-1) "]";
  t = scan("a,'b,c',d", 2, ",", "q");    put "single [" t +(-1) "]";
  t = scan('a,"b,c",d', 2, ",", "qr");   put "qr     [" t +(-1) "]";
  t = scan('a, "b,c" ,d', 2, ",", "r");  put "r      [" t +(-1) "]";
  t = scan('"a""b"', 1, ",", "qr");      put "double [" t +(-1) "]";
  t = scan('"a"b', 1, ",", "qr");        put "part   [" t +(-1) "]";
  /* an unmatched quote: the count's sign sets the reading direction */
  t = scan('a,b",c,d', 2, ",", "q");     put "left   [" t +(-1) "]";
  t = scan('a,b",c,d', -2, ",", "q");    put "right  [" t +(-1) "]";
  /* b counts from the right whatever the sign */
  t = scan('a b c d', 2, " ", "b");      put "b+     [" t +(-1) "]";
  t = scan('a b c d', -2, " ", "b");     put "b-     [" t +(-1) "]";
  t = scan('a,,"b,c",,d', 3, ",", "mq"); put "mq     [" t +(-1) "]";
  t = scan('a	b c', 2, , "h");           put "h      [" t +(-1) "]";
  t = scan('a b', 1, " ", "z");          put "bad    [" t +(-1) "]";
  t = scanq('a.b "c d",e', 2);           put "scanq  [" t +(-1) "]";
  t = scanq('a "b c" d', -1);            put "scanq- [" t +(-1) "]";

  n1 = countw('a,"b,c",d', ",", "q");
  n2 = countw('a,b",c,d', ",", "q");
  n3 = countw('a,b",c,d', ",", "bq");
  n4 = countw('a,,"b,c",,d', ",", "mq");
  n5 = countw(trimn(' '), ",", "m");
  put n1= n2= n3= n4= n5=;
run;

data _null_;
  s = 'a,"b,c",d';
  do n = 1 to 3, -2;
    call scan(s, n, p, l, ",", "qr"); put "call " n= p= l=;
  end;
  call scan(' a , "b" ', 2, p, l, ",", "r");   put "call r " p= l=;
  call scanq('a "b c" d', 2, p, l);            put "call scanq " p= l=;
run;

data _null_;
  length word $20;
  line = 'id,"Doe, Jane",42';
  do i = 1 to countw(line, ",", "q");
    word = scan(line, i, ",", "qr");
    put i= word=;
  end;
run;

%let c = %str(a,%"b,c%",d);
%put [%scan(&c, 2, %str(,), q)] [%qscan(&c, 2, %str(,), qr)];
%put [%sysfunc(scan(&c, -2, %str(,), q))] [%sysfunc(countw(&c, %str(,), q))];
