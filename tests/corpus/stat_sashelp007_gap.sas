/* expect-rc: 1 */
/* STAT-SASHELP-007 loud gap: SASHELP members not built in yet (here
 * SASHELP.BMT, owned by STAT-SASHELP-002) are the ordinary "does not exist"
 * error, never substitute data; THICK/VOTE1980 loading does not mask it. */
options nodate nonumber;
data both; set sashelp.thick sashelp.bmt; run;
