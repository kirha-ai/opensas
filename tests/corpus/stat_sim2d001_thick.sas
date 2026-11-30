/* STAT-SIM2D-001: the documented conditional simulation of coal seam
   thickness (SAS/STAT 15.4 ch.112, PROC SIM2D statement pp.9304-9305) on a
   3 x 3 grid with two realizations (the classic RANUNI stream with
   SEED=79931; grid X outer / Y inner). Expected SIM2D tables = the SAS 9.4
   reference listing of this program; the reference prints OUTSIM= with
   PROC PRINT NOOBS, whose column layout is owned by STAT-PRINT-001, so the
   rows are written with PUT here and their expected text is the reference
   listing's values (4 decimals) in that PUT layout.
   Data: published SAS sample data (SASHELP.THICK). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc sim2d data=sashelp.thick outsim=sim;
coordinates xc=East yc=North;
simulate var=Thick numreal=2 seed=79931 scale=7.4599 range=30.1111 nugget=1e-8 form=gauss;
mean 40.1173;
grid x=0 to 20 by 10 y=0 to 20 by 10;
run;
data _null_; set sim; file print; put label $5. varname $6. _iter_ 2. gxc 4. gyc 4. svalue 9.4; run;
