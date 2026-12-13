/* BETWEEN, LIKE, IN, IS NULL/MISSING and CONTAINS used as values are 1 or 0
   (GH#97). Their left operand is the whole arithmetic or concatenation run. */
data a;
    length g $4 h $4;
    input x y g $ h $;
    datalines;
3 1 xa a
9 2 yb b
. 3 . a
0 4 ab .
;
proc sql;
    title 'between and like';
    select x, (x between 1 and 5) as inr, x between 1 and 5 as inr2, (g like 'x%') as lk,
           x not between 1 and 5 as nb, g not like 'x%' as nl from a;
    title 'in, is null, contains';
    select x, x in (3,9) as i, x not in (3,9) as ni, x is null as n1, x is not missing as n2,
           g is missing as n3, g contains 'a' as c1, g not contains 'a' as c2, g ? 'b' as c3 from a;
    title 'operands';
    select x, x+1 between 4 and 10 as b1, x*2 is null as b2, g||h like '%a%' as b3,
           (x between 1 and 5)*7 as b4, 1 + x between 4 and 5 as b5 from a;
    title 'aggregate arguments';
    select sum(x between 1 and 5) as s, count(*) as n, sum(g like '%b%') as s2,
           max(x is null) as m from a;
    title 'where on an expression';
    select x from a where x+1 between 4 and 5;
    title 'case arms';
    select x, case when x+1 between 4 and 5 then 'in' else 'out' end as z,
           case when x>0 then x between 1 and 5 else y is null end as w from a;
    title 'order by';
    select x from a order by x between 1 and 5, x;
    title 'group by';
    select x between 1 and 5 as k, count(*) as n from a group by x between 1 and 5;
    title 'created table and update';
    create table c as select x, x between 1 and 5 as inr, g like 'x%' as lk, x is null as isn from a;
    update c set inr = (x between 8 and 10), lk = (x is missing);
    select * from c;
    title 'subquery and combined';
    select x, x in (select y from a) as s1, x not in (select y from a) as s2,
           x between 1 and 5 and g like 'x%' as d1, not x between 1 and 5 as d2,
           not x is null as d3 from a;
    title 'inside functions';
    select x, (x between 1 and 5) + (g like 'x%') as s, coalesce((x in (3)), 9) as c,
           ifc(x between 1 and 5, 'Y', 'N') as f length=1 from a;
quit;

/* The DATA step WHERE takes the same operands. */
data d;
    set a;
    where x+1 between 4 and 5;
run;
proc print data=d noobs;
run;

/* Columns named like the CASE keywords stay columns. */
data e;
    start = 1;
    end = 5;
    v = 3;
    w = v;
run;
proc sql;
    title 'a column named end';
    select v between start and end as a, end between 1 and 9 as b,
           case when w = 3 then v between start and 9 else 0 end as c from e;
quit;
