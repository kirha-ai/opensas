/* An unqualified * next to other select items (GH#78): expanded in place,
   remerged when * brings columns the query does not group by. CREATE TABLE
   warns for each repeated column name, hence the warning exit code.
   expect-rc: 1 */
data ae;
    input subj $ term $ sev;
    datalines;
s1 head 1
s2 nausea 2
s3 head 3
s4 rash 1
;
data a;
    input id x;
    datalines;
1 10
2 20
3 30
;
data b;
    input id y;
    datalines;
2 200
3 300
4 400
;
proc sql;
    title 'remerge by group';
    select *, count(*) as n from ae group by term order by n desc, subj;
    title 'star after an aggregate';
    select count(*) as n, * from ae;
    title 'star with only the group column';
    select *, count(*) as n from ae(keep=term) group by term;
    title 'join';
    select *, x+y as z from a, b where a.id=b.id;
    title 'create from a join keeps one column per name';
    create table c as select * from a, b where a.id=b.id order by a.id desc;
    select * from c;
    create table d as select *, x+y as z from a, b where a.id=b.id;
    select * from d;
    create table e as select *, sev from ae(obs=2);
    select * from e;
quit;

/* The created columns are named by the column alone. */
data _null_;
    set c;
    put id= x= y=;
run;
