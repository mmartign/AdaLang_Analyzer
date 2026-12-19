--  At the same shape, the value is lost when the handler raises again or
--  writes the target itself, and a local of the subprogram dies with it
--  when the handler of the body completes.
with Ada.Text_IO; use Ada.Text_IO;
procedure Precision_Overwritten_Assignment_Handler_Completes_Finding
  (Src : String; OK : out Boolean)
is
   procedure Reraise (Name : String; Done : out Boolean) is
      F : File_Type;
   begin
      Done := False;
      Open (F, In_File, Name);
      Close (F);
      Done := True;
   exception
      when others =>
         raise;
   end Reraise;

   procedure Handler_Writes (Name : String; Done : out Boolean) is
      F : File_Type;
   begin
      Done := False;
      Open (F, In_File, Name);
      Close (F);
      Done := True;
   exception
      when others =>
         Done := False;
   end Handler_Writes;

   procedure Local_Target (Name : String) is
      F : File_Type;
      X : Integer;
   begin
      X := 0;
      Open (F, In_File, Name);
      Close (F);
      X := 1;
      Put_Line (Integer'Image (X));
   exception
      when others =>
         null;
   end Local_Target;
begin
   Reraise (Src, OK);
   Handler_Writes (Src, OK);
   Local_Target (Src);
end Precision_Overwritten_Assignment_Handler_Completes_Finding;
