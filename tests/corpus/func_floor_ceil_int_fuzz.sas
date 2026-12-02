/* BUG-floorfuzz: FLOOR, CEIL and INT behave as floor(x+1e-12) and
   ceil(x-1e-12) computed in double precision (INT: FLOOR for x>=0, CEIL
   below). opensas snapped when |x-round(x)|<1e-12, which differs at the
   boundary. Expected lines are the SAS 9.4 log (run of 2026-12-02). */
data _null_;
 a=floor(-1e-12); b=floor(1000-1.01e-12); c=floor(1-1e-12); d=floor(1-1.01e-12); e=floor(1-0.99e-12);
 put a= b= c= d= e=;
 a=ceil(1e-12); b=ceil(1000+1.01e-12); c=ceil(1+1e-12); d=ceil(1+1.01e-12); e=ceil(1+0.99e-12);
 put a= b= c= d= e=;
 a=int(1-1e-12); b=int(1-1.01e-12); c=int(1-0.99e-12); d=int(-1+1e-12); e=int(-1+1.01e-12); f=int(-1+0.99e-12);
 put a= b= c= d= e= f=;
 a=int(1e-12); b=int(-1e-12); c=int(1000-1.01e-12); d=int(1000-0.5e-12); e=int(2-1e-12); f=int(2-1.1e-12);
 put a= b= c= d= e= f=;
 a=floor(2-1e-12); b=floor(2-1.1e-12);c=floor(2-0.9e-12); d=floor(-2-1e-12); e=floor(-2-1.1e-12); f=floor(-2-0.9e-12);
 put a= b= c= d= e= f=;
 a=ceil(2+1e-12); b=ceil(2+1.1e-12);c=ceil(2+0.9e-12); d=ceil(-2+1e-12); e=ceil(-2+1.1e-12); f=ceil(-2+0.9e-12);
 put a= b= c= d= e= f=;
 a=floor(1e6-1e-10); b=floor(1e6-1.2e-10); c=floor(1e6-2e-10); d=floor(1e9-1e-7);e=floor(1e9-2e-7); f=floor(1e9-5e-7);
 put a= b= c= d= e= f=;
 a=floor(0.5); b=floor(-0.5); c=ceil(0.5); d=ceil(-0.5); e=int(-0.5); f=int(2.999999999999);
 put a= b= c= d= e= f=;
 a=floorz(1-1e-13); b=ceilz(1+1e-13); c=intz(1-1e-13); d=floor(1-1e-13); e=floor(100-1e-11); f=floor(100-1e-12);
 put a= b= c= d= e= f=;
 a=floor(-1.01e-12); b=floor(-0.99e-12); c=ceil(1.01e-12); d=ceil(0.99e-12); e=int(1-1e-12+1e-14); f=floor(1e-12*(-1));
 put a= b= c= d= e= f=;
 a=floor(3-1e-12); b=floor(3-1.0001e-12); c=floor(3-0.9999e-12); d=floor(7-1e-12); e=floor(7-1.0001e-12); f=floor(7-0.9999e-12);
 put a= b= c= d= e= f=;
 a=floor(1e4-1e-12); b=floor(1e4-3e-12); c=floor(1e4-0.9e-12); d=floor(1e5-1e-11); e=floor(1e5-3e-11); f=floor(1e5-1e-12);
 put a= b= c= d= e= f=;
run;
