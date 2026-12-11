--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Libadalang.Analysis;

--  The forms of Ada 83 that later editions made obsolescent (RM Annex J),
--  for Obsolescent_Feature. Whether the source is of an edition where they
--  are obsolescent is decided where findings are reported
--  (Language_Versions.Permits). Private to the Checks subsystem.
private package Adalang_Analyzer.Checks.Legacy is

   procedure Analyze_Node
     (Unit : Libadalang.Analysis.Analysis_Unit;
      Node : Libadalang.Analysis.Ada_Node'Class);
   --  Runs every enabled check of this package keyed on Node's own kind.

end Adalang_Analyzer.Checks.Legacy;
