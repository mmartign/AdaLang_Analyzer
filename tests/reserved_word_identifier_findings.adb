--  Identifiers that later editions of Ada made reserved words: legal in
--  Ada 83, rejected by a compiler of a later edition. Eleven declarations
--  and eleven references, 22 Reserved_Word_Identifier findings;
--  "pragma Interface" is legal in every edition and is not one (it is an
--  Obsolescent_Feature finding, RM J.12).
--  Total comes first and takes the sum because Libadalang reads
--  "is Abstract" and a statement that starts with Abstract as the
--  reserved word (see docs/src/configuration.md).
procedure Reserved_Word_Identifier_Findings is
   Total        : Integer := 0;
   Abstract     : Integer := 1;
   Aliased      : Integer := 2;
   Protected    : Integer := 3;
   Requeue      : Integer := 4;
   Tagged       : Integer := 5;
   Until        : Integer := 6;
   Interface    : Integer := 7;
   Overriding   : Integer := 8;
   Synchronized : Integer := 9;
   Some         : Integer := 10;
   Parallel     : Integer := 11;
   procedure External;
   pragma Interface (C, External);
begin
   Total := Abstract + Aliased + Protected + Requeue + Tagged + Until
     + Interface + Overriding + Synchronized + Some + Parallel;
   External;
end Reserved_Word_Identifier_Findings;
