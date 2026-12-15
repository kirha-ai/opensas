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
