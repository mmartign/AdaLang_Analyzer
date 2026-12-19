--  FP-208 boundary: at the same shape, a function called in prefixed
--  notation whose first formal is of mode in only reads its prefix: S is
--  only read and must be reported.
procedure Precision_Wrong_Parameter_Mode_Prefixed_Function_Finding is
   package Signals is
      type Signal is tagged record
         Count : Natural := 0;
      end record;
      function Peek (S : Signal) return Natural;
      function Peek_Unless (S : in out Signal; N : Natural) return Natural;
   end Signals;

   package body Signals is
      function Peek (S : Signal) return Natural is (S.Count);

      function Peek_Unless (S : in out Signal; N : Natural) return Natural is
      begin
         if S.Count = N then
            return 0;
         end if;
         return S.Peek;
      end Peek_Unless;
   end Signals;

   S : Signals.Signal;
   R : Natural;
begin
   R := S.Peek_Unless (2);
   pragma Unreferenced (R);
end Precision_Wrong_Parameter_Mode_Prefixed_Function_Finding;
