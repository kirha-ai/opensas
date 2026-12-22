/* `put (vars)(:);` is list output with each variable's stored format
   (SAS 9.4: `put (a x d)(:);` -> `1.5 10.00 04OCT2014`); `(=:)` and `(=)`
   name the values; `(:)` also covers special lists and arrays. */
data _null_;
  length c $5; format x 6.2 d date9.; x=10; d='04oct2014'd; a=1.5; c='ab'; m=.;
  array arr{3} p q r (1,2,3);
  put (_all_)(:);
  put (_numeric_)(:);
  put (a x d)(:);
  put (a x d)(=:);
  put (a x d c m)(:);
  put (c m a)(:);
  put (arr{*})(:);
  put (a x)(: 8.1);
  put (a x)(:) 'end';
  put 'S' (a c)(:) 'T';
  put (a x)(+1 :);
run;
