--  The prefix of the call returned is an in out actual, read and written,
--  though another actual of the call writes a part of it: mode in out is
--  the right one (GNATcoll's Opt_Parse.Parse).
procedure Precision_Wrong_Parameter_Mode_Returned_Prefix_Clean is

   package Parsers is
      type Data is array (1 .. 4) of Integer;
      type Parser is tagged record
         Values : Data := (others => 0);
         Last   : Integer := 0;
      end record;

      function Run
        (Self : in out Parser; Last : out Integer) return Boolean;

      function Parse (Self : in out Parser) return Boolean;
   end Parsers;

   package body Parsers is
      function Run
        (Self : in out Parser; Last : out Integer) return Boolean is
      begin
         Self.Values (1) := Self.Values (2);
         Last := Self.Values (1);
         return Last > 0;
      end Run;

      function Parse (Self : in out Parser) return Boolean is
      begin
         return Self.Run (Self.Last);
      end Parse;
   end Parsers;

   P : Parsers.Parser;
begin
   if P.Parse then
      null;
   end if;
end Precision_Wrong_Parameter_Mode_Returned_Prefix_Clean;
