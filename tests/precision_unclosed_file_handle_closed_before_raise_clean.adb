--  Repository sweep finding (2026-12-19, FP-210): a handler of a block is
--  entered with the file open only when a statement that can raise runs
--  while it is open; here each file is closed right after it is created
--  (adacovex's VCS tests). And a close under "Flag and then Is_Open (F)"
--  closes the file whenever it is open (adacovex's Read_Settings).
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Closed_Before_Raise_Clean is

   procedure Markers (Base : String) is
      F : File_Type;
   begin
      begin
         Create (F, Out_File, Base & "/.fslckout");
         Close (F);
         Create (F, Out_File, Base & "/_FOSSIL_");
         Close (F);
      exception
         when others =>
            null;
      end;
   end Markers;

   function Settings (Path : String) return Natural is
      F       : File_Type;
      Open_Ok : Boolean := False;
      Length  : Natural := 0;
   begin
      begin
         Open (F, In_File, Path);
         Open_Ok := True;
      exception
         when others =>
            return 0;
      end;
      while not End_Of_File (F) loop
         Length := Length + Get_Line (F)'Length;
      end loop;
      if Open_Ok and then Is_Open (F) then
         Close (F);
      end if;
      return Length;
   end Settings;
begin
   Markers ("fossil");
   if Settings ("adacovex.toml") = 0 then
      null;
   end if;
end Precision_Unclosed_File_Handle_Closed_Before_Raise_Clean;
