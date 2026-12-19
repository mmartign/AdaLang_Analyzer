--  A value set before statements that can raise outlives them when an
--  exception handler completes without raising or writing it: after a
--  handler of the body, the caller reads an out parameter ("OK := False;
--  Open (...); ...; OK := True;" with a handler that only closes the file;
--  adacovex's Copy_File, acx-A); after a handler of an inner block, the
--  code after the block reads it.
with Ada.Text_IO; use Ada.Text_IO;
procedure Precision_Overwritten_Assignment_Handler_Completes_Clean
  (Src : String; OK : out Boolean; Count : out Natural)
is
   procedure Copy (Name : String; Done : out Boolean) is
      F : File_Type;
   begin
      Done := False;
      Open (F, In_File, Name);
      Close (F);
      Done := True;
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
   end Copy;

   procedure Probe (Name : String; Done : out Boolean) is
      F : File_Type;
   begin
      Done := False;
      Open (F, In_File, Name);
      Close (F);
      Done := True;
   exception
      when others =>
         null;
   end Probe;

   Lines : Natural := 0;
   F     : File_Type;
begin
   Copy (Src, OK);
   Probe (Src, OK);
   begin
      Lines := 0;
      Open (F, In_File, Src);
      Skip_Line (F);
      Close (F);
      Lines := 1;
   exception
      when others =>
         null;
   end;
   Count := Lines;
end Precision_Overwritten_Assignment_Handler_Completes_Clean;
