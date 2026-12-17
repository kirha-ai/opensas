/* GH#103: new numeric members use the specified width. Existing ones keep theirs. */
data sample;
    array a{2} 8 x y;
    a{2} = 42;
    array b{2,2} 3 n1-n4;
    b{2,1} = 36.6;
    length wide 8;
    array mixed{2} 4 wide narrow;
    wide = 36.6;
    narrow = 36.6;
run;
data _null_;
    set sample;
    put x= y=;
    put n3 hex16.;
    put wide hex16.;
    put narrow hex16.;
run;

/* Temporary numerics keep the full double. Only x has its length restored. */
data widths;
    array t{2} 3 _temporary_;
    array g{2} 4 x u;
    length x 8;
    t{1}=36.6;
    tt=t{1};
    x=36.6;
    u=36.6;
    put tt= hex16.;
run;
data _null_;
    set widths;
    lx=vlength(x);
    lu=vlength(u);
    put lx= lu=;
    put x= hex16.;
    put u= hex16.;
run;

/* An explicit ARRAY width of 8 before SET wins over the four-byte input. */
data widened;
    array a[1] 8 u;
    set widths;
    u=36.6;
run;
data _null_;
    set widened;
    bytes=vlength(u);
    put bytes= u= hex16.;
run;
