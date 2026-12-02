/* PROC SQL listing, two rules run on SAS 9.4 (2026-12-02):
   1. A column is headed by its label when it has a nonblank one — its own
      label= or the label inherited from the source variable, also under an
      AS alias (`select id as k` is headed Subject ID); label=' ' gives the
      name back.
   2. A query that returns no rows prints nothing, not even the title, and
      logs "NOTE: No rows were selected."
   opensas headed every column by its name and printed the heading of an
   empty result. SAS breaks a long label over several heading lines; opensas
   keeps it on one line (its own listing layout). */
data s; id=1; grp='a'; v=10.5; output; id=2; grp='b'; v=20; output;
  label id='Subject ID' v='Value';
run;
title 'T1 inherited labels';
proc sql; select id, grp, v from s; quit;
title 'T2 alias keeps the label, label= replaces it';
proc sql; select id as k, grp as g label='Group', v label='V', v*2 as w from s; quit;
title 'T3 blank label gives the name back';
proc sql; select id label=' ', v label='', max(v) as m label='Max V' from s; quit;
title 'T4 join and union';
proc sql; select a.id, b.v from s a, s b where a.id=b.id; select id, v from s union select id, v from s; quit;
title 'T5 no rows: nothing printed';
proc sql; select id from s where id>9; quit;
title 'T6 only the nonempty query prints';
proc sql; select id from s where id>9; select 'after' as x from s(obs=1); quit;
title;
