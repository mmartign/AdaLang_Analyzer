--  What the choices of a case statement do not give. Wrong_Choice: the
--  alternative is for 3, not 2. Rest_Choice: "others" is for every value
--  but 2. Changed: the alternative adds 1 to the selector before the call.
--  Call_Writes: a call in the alternative writes the global the selector
--  read. Subtype_Choice: a choice that is a subtype adds nothing, and the
--  subtype holds 1 and 3. Wide_Range: the range of the choice goes past 10.
--  Wrong_Multi: Failed is one of the choices. After_Case: past the end of
--  the case statement the selector may be any value. GNATprove 16.1.0
--  refuses each.
package Verification_Mutation_Case_Choices with SPARK_Mode is

   type State_T is (Idle, Busy, Done, Failed);
   subtype Few_T is Integer range 1 .. 3;

   Status : State_T := Idle;

   procedure Need_Busy
     with Global => (Proof_In => Status), Pre => Status = Busy;

   procedure Need_Active (S : State_T) with Pre => S in Busy | Done;

   procedure Need_Two (X : Integer) with Pre => X = 2;

   procedure Need_Small (X : Integer) with Pre => X in 1 .. 10;

   procedure Reset with Global => (Output => Status);

   procedure Wrong_Choice (A : Integer);

   procedure Rest_Choice (B : Integer);

   procedure Changed (Y : Integer) with Pre => Y < Integer'Last;

   procedure Call_Writes;

   procedure Subtype_Choice (D : Integer);

   procedure Wide_Range (E : Integer);

   procedure Wrong_Multi (S : State_T);

   procedure After_Case (H : Integer);

end Verification_Mutation_Case_Choices;
