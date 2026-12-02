--  In an alternative of a case statement, the selector is one of the
--  alternative's choices; in an alternative "others", none of the choices
--  of the rest. Param: a parameter and a value. Global: a global object of
--  an enumeration type, which the callee's precondition reads. Local: a
--  local object of a subtype, after a join, without "others". Multi: two
--  choices of an enumeration type. Ranges: a range of values, which
--  proves a call's precondition and the range check of an assignment.
--  Rest: the choices of the rest, a value and a range, do not hold.
--  Named: a named number and a constant as choices. In_Loop: a case
--  statement in the body of a loop. GNATprove 16.1.0 proves every check.
package Verification_Case_Choices with SPARK_Mode is

   type State_T is (Idle, Busy, Done, Failed);
   subtype Small_T is Integer range 1 .. 10;

   Status : State_T := Idle;

   Limit : constant := 7;
   Low   : constant Integer := 3;

   procedure Need_Busy
     with Global => (Proof_In => Status), Pre => Status = Busy;

   procedure Need_Active (S : State_T) with Pre => S in Busy | Done;

   procedure Need_Two (X : Integer) with Pre => X = 2;

   procedure Need_Small (X : Integer) with Pre => X in 1 .. 10;

   procedure Need_Other (X : Integer)
     with Pre => X /= 2 and then X not in 4 .. 6;

   procedure Need_Limit (X : Integer) with Pre => X = Limit;

   procedure Param (Y : Integer);

   procedure Global;

   procedure Local (Flag : Boolean);

   procedure Multi (S : State_T);

   procedure Ranges (Y : Integer; R : out Small_T);

   procedure Rest (Y : Integer);

   procedure Named (Y : Integer);

   procedure In_Loop (Y : Integer);

end Verification_Case_Choices;
