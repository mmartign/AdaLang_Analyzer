--  Repository sweep finding (2026-12-19, FP-210): a handler of a block
--  whose last statement opens the file is entered only when the open, or
--  a statement before it, raised: the file is not open there ("begin Open
--  (F, In_File, Path); exception when others => return ""; end;",
--  adacovex's Go_Module_Path; the open in an if statement, AWS's
--  Get_File_Data; a handler raising to an outer handler that closes,
--  globe-3d's GL.IO.Load).
with Ada.Text_IO; use Ada.Text_IO;

procedure Precision_Unclosed_File_Handle_Open_Ends_Block_Clean is
   Not_Found : exception;

   function First_Line (Path : String) return String is
      F : File_Type;
   begin
      begin
         Open (F, In_File, Path);
      exception
         when others =>
            return "";
      end;
      declare
         Line : constant String := Get_Line (F);
      begin
         Close (F);
         return Line;
      end;
   end First_Line;

   function Maybe_Open (Path : String; Wanted : Boolean) return Natural is
      F : File_Type;
   begin
      begin
         if Wanted then
            Open (F, In_File, Path);
         end if;
      exception
         when Name_Error =>
            return 0;
      end;
      if Is_Open (F) then
         Close (F);
      end if;
      return 1;
   end Maybe_Open;

   function Load (Path : String) return Natural is
      F : File_Type;
   begin
      begin
         Open (F, In_File, Path);
      exception
         when Name_Error =>
            raise Not_Found with Path;
      end;
      Close (F);
      return 1;
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         raise;
   end Load;
begin
   if First_Line ("a") = "" and then Maybe_Open ("b", True) + Load ("c") = 0
   then
      null;
   end if;
end Precision_Unclosed_File_Handle_Open_Ends_Block_Clean;
