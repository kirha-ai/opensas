/* expect-rc: 2
   STAT-SIM2D-003 remainder: RESTORE IN= reads an item store written by
   PROC VARIOGRAM STORE (p.9314), which is itself a gap (STAT-VARIOGRAM-013),
   so RESTORE and its INFO options stay a visible D-009 gap with no
   simulated values. Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc sim2d outsim=u;
simulate numreal=1 seed=5 scale=2 range=1 form=gauss;
grid x=0,1 y=0,1 npts=all / label=('first' 'second');
restore in=work.vstore / info;
run;
