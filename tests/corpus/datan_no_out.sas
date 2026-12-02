/* GAP-sysinfometa: a step that creates a data set without naming it writes
   WORK.DATA1, DATA2, ... (the DATAn convention) and leaves its input as it
   was. PROC RANK and PROC STANDARD without OUT= used to replace their input,
   PROC TRANSPOSE without OUT= was refused. Every line below is what SAS 9.4
   M9 writes for this program. */
data a; x=3; y=1; output; x=1; y=5; output; run;
proc rank data=a; var x; run;
proc standard data=a mean=0; var y; run;
proc transpose data=a; var x; run;
data; z=1; run;
data _null_; set a; put 'A ' x= y=; run;
data _null_; set data1; put 'DATA1 ' x= y=; run;
data _null_; set data2; put 'DATA2 ' x= y=; run;
data _null_; set data3; put 'DATA3 ' _name_= col1= col2=; run;
data _null_; set data4; put 'DATA4 ' z=; run;
