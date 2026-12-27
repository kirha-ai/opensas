/* BUG-hashoutputname: a member that h.output() created under a COMPUTED name
   (`dataset: 'o' || nm`) kept a pointer to that name in per-row memory, so a
   later step that printed the member's own name crashed. */
data have; do k = 1 to 3; v = k * 10; output; end; run;
data _null_;
  if 0 then set have;
  length nm $8;
  nm = 'ut';
  declare hash h(dataset: 'have', ordered: 'a');
  h.defineKey('k');
  h.defineData('k', 'v');
  h.defineDone();
  rc = h.output(dataset: 'o' || nm);
  stop;
run;
proc append base=out data=have(obs=1); run;
proc sort data=out; by descending k; run;
proc print data=out; run;
proc contents data=out; run;
