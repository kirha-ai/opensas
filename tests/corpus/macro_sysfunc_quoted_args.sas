/* GAP-sysfuncmore: quotes in %SYSFUNC arguments. A comma or parenthesis inside
   quotes belongs to the argument, with or without %STR. A quote written %' or
   %", or left without a partner by %BQUOTE / %SUPERQ, opens nothing, so the
   commas after it split. A CAT-family item with such an open quote gets the
   closing one appended. Checks quoting and argument boundaries in the output. */
%put T01=[%sysfunc(length("a,b"))];
%put T02=[%sysfunc(length('a,b'))];
%put T03=[%sysfunc(ifn("a,b"="a,b",1,2))];
%let s="a,b";
%put T05=[%sysfunc(length(&s))];
%put T06=[%sysfunc(length(%str("a,b")))];
%put T07=[%sysfunc(length(%bquote("a,b")))];
%put T09=[%sysfunc(length(%str(a,b)))];
%let q=O%str(%')Neil;
%put T10=[%sysfunc(tranwrd(&q,%str(%'),%str(%'%')))];
%put T11=[%sysfunc(compress(&q,%str(%')))];
%put T12=[%sysfunc(countc(%str(a%"b,c%"),%str(%")))];
%put T13=[%sysfunc(catx(",",a,b))];
%put T14=[%sysfunc(compress("a,b,c",","))];
%put T15=[%sysfunc(compress(a.b.c,'.'))];
%put T18=[%sysfunc(length("a)b"))];
%put T19=[%sysfunc(length("a(b"))];
%put T20=[%sysfunc(upcase("a""b,c"))];
%put T21=[%sysfunc(upcase("it's,ok"))];
%put T26=[%qsysfunc(upcase("a,b"))];
%put T31=[%index("a,b",b)];
%put T32=[%length("&s")];
%put T42=[%sysfunc(compress(abc,%str(%")))];
%put A1=[%qsysfunc(catx(-,%str(%")a,b))];
%put A2=[%qsysfunc(catx(-,%str(%')a,b,c))];
%put A3=[%qsysfunc(catx(-,a%str(%"),b))];
%put A4=[%qsysfunc(catx(-,%str(%"a),b%str(%")))];
data _null_; call symputx('d', "O'Brien"); run;
%put A5=[%qsysfunc(catx(-,%bquote(&d),x))];
%put A6=[%qsysfunc(catx(-,%superq(d),x))];
%put A9=[%qsysfunc(catx(-,"a,b",x))];
%put B2=[%sysfunc(ifc(1,"x,y","n"))];
%put B3=[%qsysfunc(catx(-,'a,)b',x))];
%put B4=[%sysfunc(length("a,b" "c,d"))];
%put B5=[%qsysfunc(catx(-,%str(a%'b),c,d%str(%')e))];
%put B6=[%qsysfunc(translate(a.b,%str(%'),.))];
%put B7=[%length(%superq(d))];
%put B8=[%qscan(%superq(d)%str(,)z,2,%str(,))];
%put B9=[%sysfunc(length(%unquote("a,b")))];
%put C1=[%sysfunc(upcase( "a,b" ))];
%put C2=[%sysfunc(countw(%bquote("a,b",c),%str(,)))];
%put D1=[%qsysfunc(catx(-,%str(%'a,b%'),x))];
%put D2=[%qsysfunc(catx(-,%bquote('a,b'),x))];
%let v='p,q';
%put D3=[%qsysfunc(catx(-,&v,x))];
%put D4=[%qsysfunc(catx(-,%superq(v),x))];
%put D5=[%qsysfunc(catx(-,x%str(%"),y%str(%"),z))];
%macro m(a,b); %put D6=[&a][&b]; %mend; %m("p,q",r)
%put D7=[%scan(%str(a%'b,c),2,%str(,))];
%put D8=[%qsysfunc(catx(-,%str(%"),x))];
%macro t; %let q=%str(%'); %let n=%bquote(O'Neil);
%if &q = %str(%') %then %put E6=eq; %else %put E6=ne;
%if %bquote(&n) = O%str(%')Neil %then %put E7=eq; %else %put E7=ne;
%put E8=%index(&n,%str(%')) E9=%length(&n) F1=%scan(&n,2,%str(%'));
%mend; %t
%put E2=[%qsysfunc(upcase(%str(%')a))];
%put E1=[%qsysfunc(cats(%str(%')a,z))];
%put E3=[%qsysfunc(cats(%str(%')a%str(%'),z))];
%put E4=[%qsysfunc(cats(%str(%'%"),z))];
%put E5=[%qsysfunc(cats(%str(%'),z,%str(%'%'%')))];
%let w=%sysfunc(length("a)b;c")); %put F3=&w;
%put F4=[%upcase(%sysfunc(upcase("a);b")))];
