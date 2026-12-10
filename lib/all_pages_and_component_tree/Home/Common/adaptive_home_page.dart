import 'package:avdok/Global/layout/responsive_layout.dart';
import 'package:avdok/services/globals.dart';
import 'package:material_ui/material_ui.dart';

import '../../Onboarding/Common/onboarding_page.dart';
import '../../Onboarding/Phone/firm_details_page.dart';
import '../../Onboarding/Phone/user_details_page.dart';
import '../Phone/home_page_phone.dart';
import '../Web/home_page_web.dart';

class AdaptiveHomePage extends StatelessWidget {
  const AdaptiveHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return ResponsiveLayout(
      expandedBreakpoint: 1000,
      compact: (context) {
        final user = Globals.userDetails;
        if (user == null) return const OnboardingPage();
        if (!user.userDetailsCreated) return const UserDetailsPage();
        if (!user.firmCreated) return const FirmDetailsPage();
        return const HomePagePhone();
      },
      expanded: (context) => const HomePageWeb(),
    );
  }
}
