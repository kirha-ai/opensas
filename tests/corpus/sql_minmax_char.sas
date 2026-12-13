/* MIN and MAX over character values skip blanks, which are missing;
   a group of blanks alone gives a blank. */
data c;
  length c $3;
  id=1; c="B"; output; c=" "; output; c="C"; output;
  id=2; c=" "; output; c=" "; output;
  id=3; c="  z"; output; c="a"; output; c=""; output;
run;
data ex;
  input usubjid $ epoch $ exstdtc :$10.;
  datalines;
S1 P1 2024-01-01
S1 P2 2024-02-01
S1 P1 2024-03-01
;
run;
proc sql;
  create table j as
    select id, min(c) as mn, max(c) as mx, count(c) as n, count(distinct c) as nd, nmiss(c) as nm,
           min(case when c="B" then c else "" end) as cmn, min(upcase(c)) as umn, min(distinct c) as dmn
    from c group by id;
  create table h as select id from c group by id having min(c)="B";
  create table r as select id, c, min(c) as mn from c group by id order by id, c;
  create table k as
    select usubjid,
           min(case when epoch = "P1" then exstdtc else "" end) as p1start length=10,
           max(case when epoch = "P1" then exstdtc else "" end) as p1last length=10
    from ex group by usubjid;
  create table s as select distinct id, (select min(b.c) from c as b where b.id=a.id) as mn from c as a;
  create table e as select min(c) as mn, max(c) as mx from c where id=2;
quit;
data _null_; set j; put 'j ' id= mn=$quote5. mx=$quote5. n= nd= nm= cmn=$quote5. umn=$quote5. dmn=$quote5.; run;
data _null_; set h; put 'h ' id=; run;
data _null_; set r; put 'r ' id= c=$quote5. mn=$quote5.; run;
data _null_; set k; put p1start= p1last=; run;
data _null_; set s; put 's ' id= mn=$quote5.; run;
data _null_; set e; put 'e ' mn=$quote5. mx=$quote5.; run;
