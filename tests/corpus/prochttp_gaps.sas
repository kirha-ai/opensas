/* FEAT-prochttp (GH#138, D-038 ruling 5): the first version of PROC HTTP does
   url=, method= GET|POST, out=<fileref>, in='<string>' and HEADERS. Every other
   option or statement SAS 9.4 documents (Procedures Guide, HTTP Procedure,
   "Summary of Optional Arguments") is valid SAS that opensas does not do: a
   NAMED gap, never a silent no-op. Each step stops at its statement, so
   nothing is sent (the address is a closed loopback port anyway).
   NOSYNTAXCHECK only so that every step is reached. expect-rc: 2 */
options nosyntaxcheck;
filename resp temp;
filename hdrs temp;
proc http url="http://127.0.0.1:9/never" out=resp headerout=hdrs; run;
proc http url="http://127.0.0.1:9/never" out=resp headerin=hdrs; run;
proc http url="http://127.0.0.1:9/never" out=resp ct="application/json" in='{}'; run;
proc http url="http://127.0.0.1:9/never" out=resp webusername="someone" webpassword="invented"; run;
proc http url="http://127.0.0.1:9/never" out=resp oauth_bearer="invented"; run;
proc http url="http://127.0.0.1:9/never" out=resp proxyhost="proxy.invalid" proxyport=8080; run;
proc http url="http://127.0.0.1:9/never" out=resp timeout=30; run;
proc http url="http://127.0.0.1:9/never" out=resp maxredirects=2; run;
proc http url="http://127.0.0.1:9/never" out=resp nofollowloc; run;
proc http url="http://127.0.0.1:9/never" out=resp clear_cache; run;
proc http url="http://127.0.0.1:9/never" out=resp query=("a"="1" "b"="2"); run;
proc http url="http://127.0.0.1:9/never" out=resp in=hdrs; run;
proc http url="http://127.0.0.1:9/never" out=resp in=form("a"="1"); run;
proc http url="http://127.0.0.1:9/never" out=resp method="put" in='x'; run;
proc http url="http://127.0.0.1:9/never" out=resp method=delete; run;
proc http url="http://127.0.0.1:9/never" out=resp; debug level=1; run;
proc http url="http://127.0.0.1:9/never" out=resp; sslparms "sslcalistloc"="ca.pem"; run;
proc http url="http://127.0.0.1:9/never" out=resp in='x'; headers "Transfer-Encoding"="chunked"; run;
%put exists=%symexist(SYS_PROCHTTP_STATUS_CODE);
