--  At the shape of the returned-prefix regression: the parameter is only
--  set, never read. Must fire.
procedure Precision_Wrong_Parameter_Mode_Returned_Value_Finding is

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
         Self := (Values => (others => 1), Last => 4);
         return True;
      end Parse;
   end Parsers;

   P : Parsers.Parser;
begin
   if P.Parse then
      null;
   end if;
end Precision_Wrong_Parameter_Mode_Returned_Value_Finding;
