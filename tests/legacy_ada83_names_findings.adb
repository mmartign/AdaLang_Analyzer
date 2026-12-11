--  The Ada 83 names of the predefined generics, and the Ada 83 address
--  clause, are the same constructs as their Ada 95 forms:
--  No_Unchecked_Deallocation, No_Unchecked_Conversion, Use_After_Free,
--  Constant_Overlay and Not_Imported_Overlay each report one finding.
with Unchecked_Deallocation;
with Unchecked_Conversion;
procedure Legacy_Ada83_Names_Findings is
   type Cell is record
      Value : Integer;
   end record;
   type Cell_Access is access Cell;
   procedure Free is new Unchecked_Deallocation (Cell, Cell_Access);
   function To_Integer is new Unchecked_Conversion (Character, Integer);

   Item  : Cell_Access := new Cell'(Value => 3);
   Copy  : Cell_Access := Item;
   Total : Integer;

   Limit : constant Integer := 5;
   Alias : Integer;
   for Alias use at Limit'Address;
begin
   Free (Item);
   Total := Copy.Value + Alias + To_Integer ('A');
   Alias := Total;
end Legacy_Ada83_Names_Findings;
