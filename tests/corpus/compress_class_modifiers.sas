/* COMPRESS class modifiers route through the shared class machinery
   (classMod/matchesClass): keep-mode k with n/l/u and remove-mode with
   a/d/p/s. Regression guard for BUG-compressclass (silent drop of every
   class modifier beyond a/d/p/s). Unknown modifier errors loudly (D-002);
   the bad row prints missing — and since COMPRESS is a CHARACTER function that
   missing is a BLANK CHARACTER, not the numeric `.` this golden used to show
   (BUG-scanmissingtype). The vtype line below pins the type, so the assertion
   is STRONGER than the `bad=.` it replaces, not weaker.
   (GAP-scanmore: the bad letter is now a warning, rc 0 — see below.) */
data _null_;
  kn = compress('a b!c@d',,'kn');
  kl = compress('AbCdEf',,'kl');
  ku = compress('AbCdEf',,'ku');
  kd = compress('a1b2c3',,'kd');
  ka = compress('Ab c9!',,'ka');
  kf = compress('9a_b!',,'kf');
  rp = compress('a,b!c.',,'p');
  rs = compress('a b c',,'s');
  rd = compress('a1b2',,'d');
  put "kn=" kn / "kl=" kl / "ku=" ku / "kd=" kd / "ka=" ka / "kf=" kf
      / "rp=" rp / "rs=" rs / "rd=" rd;
run;

/* an invalid modifier letter is a WARNING and is ignored (SAS 9.4: "In a call to the
   COMPRESS function or routine, the modifier \"Z\" not valid."); the call still runs. */
data _null_;
  bad = compress('abc',,'kz');
  badt = vtype(bad);
  put "bad=" bad;
  put "badtype=" badt;
run;
