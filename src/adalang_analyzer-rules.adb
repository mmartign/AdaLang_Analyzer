--  AdaLang Analyzer
--
--  Copyright (C) 2026, Spazio IT
--
--  SPDX-License-Identifier: GPL-3.0-or-later

with Adalang_Analyzer.Text_Utils;

package body Adalang_Analyzer.Rules is

   function Quality_Name (Quality : Software_Quality) return String is
   begin
      case Quality is
         when Quality_Security       => return "Security";
         when Quality_Reliability    => return "Reliability";
         when Quality_Maintainability => return "Maintainability";
      end case;
   end Quality_Name;

   function Severity_Name (Severity : Issue_Severity) return String is
   begin
      case Severity is
         when Severity_Blocker => return "Blocker";
         when Severity_High    => return "High";
         when Severity_Medium  => return "Medium";
         when Severity_Low     => return "Low";
      end case;
   end Severity_Name;

   function Profile_Of (Rule : Rule_Kind) return Check_Profile is
   begin
      for Listed of Bug_Risk_Rules loop
         if Listed = Rule then
            return Bug_Risk_Profile;
         end if;
      end loop;
      for Listed of Style_Rules loop
         if Listed = Rule then
            return Style_Profile;
         end if;
      end loop;
      return No_Profile;
   end Profile_Of;

   function Profile_Name (Profile : Check_Profile) return String is
     (case Profile is
         when Bug_Risk_Profile => "bug-risk",
         when Style_Profile    => "style",
         when No_Profile       => "");

   function Lookup_Rule_Kind
     (Name : String; Found : out Boolean) return Rule_Kind
   is
      Normalized : constant String := Text_Utils.Normalize_Rule_Name (Name);
   begin
      for R in Rule_Kind loop
         if Text_Utils.Normalize_Rule_Name
              (To_String (Rule_Infos (R).Name)) =
            Normalized
         then
            Found := True;
            return R;
         end if;
      end loop;
      Found := False;
      return No_Goto;
   end Lookup_Rule_Kind;

end Adalang_Analyzer.Rules;
