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
