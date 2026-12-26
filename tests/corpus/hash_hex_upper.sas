/* BUG-sha256hexcase: SHA256HEX and SHA256HMACHEX write UPPERCASE hexadecimal,
   like HASHING. A nonzero flag says the message is hexadecimal text (SAS 9.4:
   sha256hex('abcd',1), sha256hex('abcd',2) and hashing('SHA256','abcd',1) are
   the digest of the two bytes AB CD; trailing blanks are no part of it), also
   for the message of HASHING_HMAC. Every value below is the SAS 9.4 (SAS
   Studio) result. Not here: hashing('md5','abcd',1) ends the SAS session with
   an exception; opensas hashes the decoded bytes. */
data _null_;
 length w $10 h1 h5 h $64 h2 $32 h3 $64 h4 $40;
 w='abcd';
 h1=sha256hex('abcd'); put 'H1 ' h1=;
 h2=put(md5('abcd'),$hex32.); put 'H2 ' h2=;
 h3=put(sha256('abcd'),$hex64.); put 'H3 ' h3=;
 h4=hashing('sha1','abcd'); put 'H4 ' h4=;
 h5=hashing('sha256','abcd'); put 'H5 ' h5=;
 h2=hashing('md5','abcd'); put 'H6 ' h2=;
 h5=hashing('SHA256','abcd',1); put 'H7 ' h5=;
 h2=hashing('crc32','abcd'); put 'H8 ' h2=;
 h5=sha256hex('abcd',1); put 'H9 ' h5=;
 h5=hashing_hmac('sha256','k','abcd'); put 'H10 ' h5=;
 h5=sha256hmachex('k','abcd'); put 'H11 ' h5=;
 lh=lengthc(sha256hex('abcd')); lm=lengthc(md5('abcd')); ls=lengthc(sha256('abcd')); lg=lengthc(hashing('md5','abcd')); put 'H12 ' lh= lm= ls= lg=;
 h=hashing('md5','abcd',0); put 'B5 ' h=;
 h=sha256hex(w,1); put 'B5 ' h=;
 h=sha256hex('abcd',2); put 'B5 ' h=;
 h=hashing_hmac('sha256','k','abcd',1); put 'B5 ' h=;
 h=hashing('md5',w); put 'B5 ' h=;
 h=put(md5(w),$hex32.); put 'B5 ' h=;
run;
