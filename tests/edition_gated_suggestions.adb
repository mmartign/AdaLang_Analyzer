--  Advice that needs a later edition: Use_For_Of_Loop and the "or" form of
--  Use_Membership need Ada 2012, Missing_Overriding_Indicator Ada 2005,
--  Membership_For_Validity Ada 95 ('Valid). The range form of
--  Use_Membership can be written in Ada 83.
procedure Edition_Gated_Suggestions is
   package Shapes is
      type Shape is tagged null record;
      procedure Draw (S : Shape);
      type Square is new Shape with null record;
      procedure Draw (S : Square);
   end Shapes;

   package body Shapes is
      procedure Draw (S : Shape) is
      begin
         null;
      end Draw;

      procedure Draw (S : Square) is
      begin
         null;
      end Draw;
   end Shapes;

   type Values is array (1 .. 3) of Integer;
   V     : Values := (others => 0);
   Total : Integer := 0;
   Small : Natural := 1;
begin
   for I in V'Range loop
      Total := Total + V (I);
   end loop;
   if Total = 1 or Total = 2 then
      Total := 0;
   end if;
   if Total >= 1 and Total <= 9 then
      Total := 1;
   end if;
   if Small in Natural then
      Total := Total + Small;
   end if;
   V (1) := Total;
end Edition_Gated_Suggestions;
