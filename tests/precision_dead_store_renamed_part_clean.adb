--  FP-223: a value stored through the renaming of a part of a local object
--  is read by the name of that object, or of another renaming of it
--  (SweetAda's LLutils). One stored through the renaming of what an access
--  value designates is read by code that is not here (its timers).
procedure Precision_Dead_Store_Renamed_Part_Clean
  (A, B : Integer; Total : out Integer)
is
   type Pair is array (0 .. 1) of Integer;
   type Cell;
   type Cell_Access is access all Cell;
   type Cell is record
      Next : Cell_Access;
   end record;

   Head : aliased Cell_Access;

   procedure Set (X : out Integer) is
   begin
      X := 7;
   end Set;

   function Sum return Pair is
      P  : Pair := (others => 0);
      Lo : Integer renames P (0);
      Hi : Integer renames P (1);
   begin
      Lo := A + B;
      Hi := 1;
      return P;
   end Sum;

   function Filled return Integer is
      P    : Pair := (others => 0);
      Hi   : Integer renames P (1);
      Same : Integer renames Hi;
   begin
      Set (Hi);
      return Same;
   end Filled;

   procedure Push (Item : Cell_Access) is
      Where : constant access Cell_Access := Head'Access;
      First : Cell_Access renames Where.all;
   begin
      Item.Next := First;
      First := Item;
   end Push;

begin
   Push (new Cell);
   Total := Sum (0) + Filled;
end Precision_Dead_Store_Renamed_Part_Clean;
