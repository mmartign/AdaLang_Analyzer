pragma SPARK_Mode;
package body Verification_Kept_State is

   package body Log with Refined_State => (State => Last) is
      Last : Integer := 0;

      procedure Note (Code : Integer) with Refined_Global => (In_Out => Last)
      is
      begin
         Last := (if Last = 0 then Code else Last);
      end Note;

      procedure Peek (V : out Integer) with Refined_Global => (Input => Last)
      is
      begin
         V := Last;
      end Peek;
   end Log;

   package body Counter with Refined_State => (State => Count) is
      procedure Bump with Refined_Global => (In_Out => Count) is
      begin
         if Count < Natural'Last then
            Count := Count + 1;
         end if;
      end Bump;
   end Counter;

   package body Enclave with Refined_State => (State => Status) is
      Status : Integer := 0;

      procedure Read_Data (Flag : Boolean)
        with Global => (In_Out => (Status, Log.State)),
             Pre => Status in 0 .. 2, Post => Status in 0 .. 2
      is
      begin
         if Flag then
            Status := 1;
         else
            Log.Note (8);
         end if;
      end Read_Data;

      procedure Tear with Global => (In_Out => Log.State) is
      begin
         Log.Note (9);
      end Tear;

      procedure Finish
        with Global => (In_Out => (Status, Log.State)), Post => Status = 3
      is
      begin
         Status := 3;
         Tear;
      end Finish;

      procedure Step (Flag : Boolean)
        with Refined_Global => (In_Out => (Status, Log.State))
      is
      begin
         if Status in 0 .. 2 then
            Read_Data (Flag);
         end if;
         Finish;
      end Step;
   end Enclave;

   procedure Helper with Global => null is
   begin
      null;
   end Helper;

   procedure Touch_Other is
   begin
      Other := Other / 2;
   end Touch_Other;

   procedure Noted is
   begin
      Log.Note (1);
   end Noted;

   procedure Twice is
   begin
      Log.Note (2);
      Counter.Bump;
   end Twice;

   procedure Quiet is
   begin
      Mode := 3;
      Helper;
   end Quiet;

   procedure Read (X : out Integer) is
   begin
      Mode := 4;
      Log.Peek (X);
   end Read;

   procedure Valued is
   begin
      Log.Note (5);
   end Valued;

   procedure Branch (Flag : Boolean) is
   begin
      if Flag then
         Mode := 1;
      else
         Log.Note (6);
      end if;
   end Branch;

   procedure Summarized is
   begin
      Mode := 7;
      Touch_Other;
   end Summarized;

   procedure Related is
   begin
      Mode := Other + 1;
      Log.Note (10);
   end Related;

   procedure Copy (A : in out Arr; B : Arr; Flag : Boolean; K : out Integer)
   is
      I : Natural := 0;
   begin
      K := 0;
      if Flag then
         K := 1;
      end if;
      while I < B'Length loop
         pragma Loop_Invariant (I <= B'Length);
         A (A'First + I) := B (B'First + I);
         I := I + 1;
      end loop;
   end Copy;

end Verification_Kept_State;
