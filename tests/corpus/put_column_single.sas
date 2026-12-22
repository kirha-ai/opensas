/* BUG-putcolumnsingle: `put var N;` is a ONE-column field at column N
   (start-start), not the format Nw. Expected values from a real SAS run. */
data _null_;
  c='abc'; n=42; m=3.14159;
  put '1:' c $ 5;
  put '3:' n 5;
  put n 12;
  put c $ 4 n;
  put c $ 3 n 10 m;
  put c $ 5 n 3;
  put n= 20;
  put m= 3 n=;
  put 'ab' c $ 5 'zz';
  put c= $ 5 n= 20;
  put c $5.;
  put n 5-8;
  put m 6.2;
run;
