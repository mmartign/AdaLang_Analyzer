--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Ada.Text_IO;

with Adalang_Analyzer.Config;

procedure Recoverable_Diagnostic_Test is

   procedure Trigger (Message : String) is
   begin
      raise Constraint_Error with Message;
   exception
      when E : others =>
         Adalang_Analyzer.Config.Report_Recoverable_Failure_Once
           (Rule       => "Test_Rule",
            Operation  => "exercise diagnostic",
            Source     => "test_input.adb",
            Occurrence => E);
   end Trigger;

   procedure Expect (Text, Expected : String) is
      Result : constant String :=
        Adalang_Analyzer.Config.Without_Memo_Marks (Text);
   begin
      if Result /= Expected then
         raise Program_Error with
           "Without_Memo_Marks (""" & Text & """) = """ & Result & """";
      end if;
   end Expect;

begin
   Trigger ("deliberate recoverable failure");
   Trigger ("deliberate recoverable failure");
   Trigger ("deliberate recoverable failure (memoized)");
   --  A report text quoting an error says the same whether Libadalang
   --  raised it afresh or again from its caches.
   Expect ("Unhandled attribute", "Unhandled attribute");
   Expect ("Unhandled attribute (memoized)", "Unhandled attribute");
   Expect ("a part: Unhandled attribute (memoized); more (memoized)",
           "a part: Unhandled attribute; more");
   Expect (" (memoized)", "");
   Expect ("", "");
   Ada.Text_IO.Put_Line ("recoverable diagnostic test passed");
end Recoverable_Diagnostic_Test;
