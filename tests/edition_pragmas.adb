--  Pragmas of each edition of Ada and Suppress for one entity, in a
--  source whose edition comes from --ada-version: tests/run_legacy_editions.sh
--  analyzes it under each of the five editions. Inline and Suppress are
--  pragmas of every edition; Volatile one since Ada 95; Assert and
--  Unsuppress since Ada 2005; Independent since Ada 2012;
--  Conflict_Check_Policy since Ada 2022. In a source of an earlier edition
--  each is implementation-defined (No_Compiler_Extensions). Suppress with
--  On is standard Ada 95 and obsolescent since Ada 2005 (RM J.10);
--  Volatile, Independent and Inline are obsolescent since Ada 2012, for
--  their aspects (RM J.15).
procedure Edition_Pragmas is
   X : Integer := 0;
   Y : Integer := 0;
   pragma Volatile (X);
   pragma Independent (Y);
   pragma Suppress (Range_Check, On => X);
   pragma Suppress (Overflow_Check);
   pragma Unsuppress (Overflow_Check);
   pragma Conflict_Check_Policy (No_Conflict_Checks);
   procedure Step;
   pragma Inline (Step);
   procedure Step is
   begin
      X := X + 1;
   end Step;
begin
   pragma Assert (X = 0);
   Step;
   Y := X;
end Edition_Pragmas;
