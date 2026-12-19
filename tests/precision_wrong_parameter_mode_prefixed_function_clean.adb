--  adi2 sweep finding (2026-12-19, FP-208): a function called in prefixed
--  notation inside an expression writes its prefix when its first formal
--  is in out, as a procedure call statement does: S is read, then written
--  by "S.Connect (N)" and by "S.Pop" (adi2's Adi.Signal.Connect_Unique).
procedure Precision_Wrong_Parameter_Mode_Prefixed_Function_Clean is
   package Signals is
      type Signal is tagged record
         Count : Natural := 0;
      end record;
      function Connect (S : in out Signal; N : Natural) return Natural;
      function Pop (S : in out Signal) return Natural;
      function Connect_Unique
        (S : in out Signal; N : Natural) return Natural;
      function Pop_Unless (S : in out Signal; N : Natural) return Natural;
   end Signals;

   package body Signals is
      function Connect (S : in out Signal; N : Natural) return Natural is
      begin
         S.Count := S.Count + N;
         return S.Count;
      end Connect;

      function Pop (S : in out Signal) return Natural is
      begin
         S.Count := S.Count - 1;
         return S.Count;
      end Pop;

      function Connect_Unique
        (S : in out Signal; N : Natural) return Natural is
      begin
         if S.Count > N then
            return 0;
         end if;
         return S.Connect (N);
      end Connect_Unique;

      function Pop_Unless (S : in out Signal; N : Natural) return Natural is
      begin
         if S.Count = N then
            return 0;
         end if;
         return S.Pop;
      end Pop_Unless;
   end Signals;

   S : Signals.Signal;
   R : Natural;
begin
   R := S.Connect_Unique (1) + S.Pop_Unless (2);
   pragma Unreferenced (R);
end Precision_Wrong_Parameter_Mode_Prefixed_Function_Clean;
