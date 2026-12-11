/ the test estate's tables: trade as an RDB holds today's rows - no date column - and a reference
/ table. Each data process loads both; the catalogue says which one each table is read from
trade:([]sym:`a`b`c`a`b`c`a;price:1 2 3 4 5 6 7f;size:10 20 30 40 50 60 70);
inst:([]sym:`a`b`c;sector:`x`y`x);
