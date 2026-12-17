/* PCTSUM with an analysis variable uses the denominator in each cell. */
data sales;
    g='A'; h='L'; x=100; y=80; output;
    g='A'; h='R'; x=100; y=70; output;
    g='B'; h='L'; x=200; y=50; output;
    g='B'; h='R'; x=0;   y=10; output;
run;
proc tabulate data=sales;
    class g h;
    var x y;
    table all, x*sum y*sum y*pctsum<x>;
    table g all, y*pctsum<X>;
    table g all, h*y*pctsum<x> all*y*pctsum<x>;
run;

/* VARIABLES is an alias for VAR, including numbered lists. */
data amounts;
    g='A'; x1=100; x2=20; x3=1; output;
    g='B'; x1=50;  x2=10; x3=1; output;
run;
proc tabulate data=amounts;
    class g;
    variables x1-x3;
    table g, x2*sum;
run;

/* VAR and FREQ in WHERE are column names. Only the FREQ statement repeats rows. */
data counts;
    g='A'; var=1; freq=2; x=100; y=10; copies=1; output;
    g='A'; var=1; freq=2; x=100; y=90; copies=3; output;
    g='B'; var=0; freq=2; x=100; y=25; copies=1; output;
run;
proc tabulate data=counts;
    class g;
    var x y;
    where var=1 and freq=2 and y>0;
    table g, x*sum y*sum y*pctsum<x>;
run;
proc tabulate data=counts;
    class g;
    var x y;
    freq copies;
    where var=1 and freq=2 and y>0;
    table g, x*sum y*sum y*pctsum<x>;
run;
