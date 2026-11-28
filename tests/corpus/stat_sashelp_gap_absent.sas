/* expect-rc: 1 */
/* STAT-SASHELP-001 loud gap: a SASHELP member that SAS ships but opensas does
 * not build in (here SASHELP.ZIPCODE) must fail visibly, never yield rows.
 * This fixture used SASHELP.BEI until STAT-SPP-001 added that member. */
options nodate nonumber;
data trees; set sashelp.zipcode; run;
