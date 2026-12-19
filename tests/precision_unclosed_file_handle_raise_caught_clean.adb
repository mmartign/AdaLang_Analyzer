--  Repository sweep finding (2026-12-19, FP-212): a raise statement in
--  statements covered by a "when others" handler goes on in that handler,
--  which closes the file: of a block (ravenadm's prescan_ports_tree) or of
--  the subprogram.
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Raise_Caught_Clean is
   Bad_Data : exception;

   procedure In_Block (Path : String) is
      H : File_Type;
   begin
      begin
         Open (H, In_File, Path);
         while not End_Of_File (H) loop
            if Get_Line (H) = "" then
               raise Bad_Data with "empty line";
            end if;
         end loop;
         Close (H);
      exception
         when others =>
            if Is_Open (H) then
               Close (H);
            end if;
      end;
   end In_Block;

   procedure In_Subprogram (Path : String; Bad : Boolean) is
      F : File_Type;
   begin
      Open (F, In_File, Path);
      if Bad then
         raise Bad_Data;
      end if;
      Close (F);
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         raise;
   end In_Subprogram;
begin
   In_Block ("a");
   In_Subprogram ("b", False);
end Precision_Unclosed_File_Handle_Raise_Caught_Clean;
