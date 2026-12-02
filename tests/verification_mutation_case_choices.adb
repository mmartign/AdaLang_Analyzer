package body Verification_Mutation_Case_Choices with SPARK_Mode is

   procedure Need_Busy is null;

   procedure Need_Active (S : State_T) is null;

   procedure Need_Two (X : Integer) is null;

   procedure Need_Small (X : Integer) is null;

   procedure Reset is
   begin
      Status := Idle;
   end Reset;

   procedure Wrong_Choice (A : Integer) is
   begin
      case A is
         when 3 =>
            Need_Two (A);
         when others =>
            null;
      end case;
   end Wrong_Choice;

   procedure Rest_Choice (B : Integer) is
   begin
      case B is
         when 2 =>
            null;
         when others =>
            Need_Two (B);
      end case;
   end Rest_Choice;

   procedure Changed (Y : Integer) is
      V : Integer := Y;
   begin
      case V is
         when 2 =>
            V := V + 1;
            Need_Two (V);
         when others =>
            null;
      end case;
   end Changed;

   procedure Call_Writes is
   begin
      case Status is
         when Busy =>
            Reset;
            Need_Busy;
         when others =>
            null;
      end case;
   end Call_Writes;

   procedure Subtype_Choice (D : Integer) is
   begin
      case D is
         when Few_T =>
            Need_Two (D);
         when others =>
            null;
      end case;
   end Subtype_Choice;

   procedure Wide_Range (E : Integer) is
   begin
      case E is
         when 1 .. 11 =>
            Need_Small (E);
         when others =>
            null;
      end case;
   end Wide_Range;

   procedure Wrong_Multi (S : State_T) is
   begin
      case S is
         when Busy | Failed =>
            Need_Active (S);
         when Idle | Done =>
            null;
      end case;
   end Wrong_Multi;

   procedure After_Case (H : Integer) is
   begin
      case H is
         when 2 =>
            null;
         when others =>
            null;
      end case;
      Need_Two (H);
   end After_Case;

end Verification_Mutation_Case_Choices;
