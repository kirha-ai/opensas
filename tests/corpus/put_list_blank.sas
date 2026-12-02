/* GAP-putlistblank: in list output the blank belongs to the LIST item just
   written and to nothing else. A formatted item gets no blank before it
   unless a list item precedes it (`put a n 8.` is `ab` + blank + the field),
   and a list item after a formatted one starts at the end of the field
   (`put n 3. n` is `  55`). A blank character value is one blank. An array
   element takes a format like a variable (`put r[i] 8.;` printed `2 8`).
   A held line (trailing @) continues by the same rule.
   Expected lines are the SAS 9.4 log (run of 2026-12-02). */
data _null_; length a $2 c $4 e $3; a='ab'; c='xy'; e=' '; n=5; m=.; d='01jan2020'd;
 array r[3] (1 2 3); array q[2] $3 ('p' 'qq'); i=2;
 put '01|' a n 8. '|';
 put '02|' n 3. n '|';
 put '03|' a $char4. n '|';
 put '04|' a n '|';
 put '05|' n 8. a '|';
 put '06|' n 8. n 8. '|';
 put '07|' a c '|';
 put '08|' e a '|';
 put '09|' a e a '|';
 put '10|' e '|';
 put '11|' e e '|';
 put '12|' a= n 8. '|';
 put '13|' n 8. a= '|';
 put '14|' a= c= '|';
 put '15|' e= a '|';
 put '16|' 'lit' a 'lit' n 'lit' '|';
 put '17|' a 'lit' '|';
 put '18|' a +1 n '|';
 put '19|' a +(-1) n '|';
 put '20|' a @10 n '|';
 put '21|' n 3. +1 a '|';
 put '22|' a : $char4. n '|';
 put '23|' n : 8. a '|';
 put '24|' r[i] 8. '|';
 put '25|' r[i] '|' r[1] r[2] '|';
 put '26|' r[i] 8.2 r[1] z5. '|';
 put '27|' r[*] '|';
 put '28|' q[i] $char5. '|' q[1] q[2] '|';
 put '29|' r[i]= '|' r[i]= 8.2 '|';
 put '30|' n= best20. '|';
 put '31|' n= 8. n= '|' n=z5. n= '|';
 put '33|' a n 8. a n '|';
 put '35|' a / '36|' n 8. a / '37|' a n;
 put '38|' (a n) ($char3. 4.) '|';
 put '40|' (a n c) (=) '|';
 put '41|' (r1-r3) (3.) '|' (r1-r3) (3. +1) '|';
 put '42|' d date9. a d a '|';
 put '43|' a $2. a $2. '|' a a $2. '|';
 put '44|' _n_ a '|' a _n_ 3. '|';
 put '45|' a n 8. -l '|' a n 8. -l a '|';
 put '46|' n best8. a '|' n comma8.2 n '|';
 put '47|' a @; put n 8. '|';
 put '48|' n 8. @; put a '|';
 put '49|' a @; put a '|';
 put '50|' a @; put 'lit' '|';
 put '51|' a= @; put n 8. '|';
run;
