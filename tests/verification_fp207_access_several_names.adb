--  FP-207: an object declared with others in one declaration ("W, H :
--  aliased int;"), whose access value is given to an imported function
--  called inside an expression, was taken to have no value at a read after
--  the call (adi2's Adi.Window.Actual_Size and its pixel tests, with
--  SDL_GetWindowSizeInPixels and SDL_ReadSurfacePixel). Asking Libadalang
--  whether such a declaration is imported fails its precondition, and the
--  look for access values taken in the region was skipped with it. None of
--  the reads below is of an object without a value, except the last one.

with Interfaces.C; use Interfaces.C;

procedure Verification_FP207_Access_Several_Names is

   function Get_Size (W, H : access int) return int
     with Import, Convention => C, External_Name => "get_size";

   procedure Check (Status : int) is
   begin
      if Status /= 0 then
         raise Program_Error;
      end if;
   end Check;

   --  The call is an actual of another call.
   function Nested return Integer is
      W, H : aliased int;
   begin
      Check (Get_Size (W'Access, H'Access));
      return Integer (W) + Integer (H);
   end Nested;

   --  The call is in the condition of an if statement.
   function In_Condition return Integer is
      W, H : aliased int;
   begin
      if Get_Size (W'Access, H'Access) = 0 then
         return Integer (W) + Integer (H);
      end if;
      return 0;
   end In_Condition;

   --  Still a definite error: no access value to A is taken.
   function Really_Uninitialized return Integer is
      A, B : int;
   begin
      B := 0;
      return Integer (A) + Integer (B);
   end Really_Uninitialized;

   Total : Integer;
begin
   Total := Nested + In_Condition + Really_Uninitialized;
   pragma Unreferenced (Total);
end Verification_FP207_Access_Several_Names;
