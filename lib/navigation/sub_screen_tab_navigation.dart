import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/navigation_provider.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/guest_login_gate.dart';

/// push로 열린 화면(FAQ, 여행지 상세 등)의 하단 탭 바를 눌렀을 때 처리.
/// 회원 전용 탭을 비회원이 누르면 로그인 안내만 띄우고, 아니면 MainShell에
/// 탭 전환을 요청한 뒤 첫 화면까지 닫는다.
Future<void> handleSubScreenTabTap(
  BuildContext context,
  WidgetRef ref,
  BottomNavTab tab,
) async {
  if (kMemberOnlyTabs.contains(tab) && isGuestUser(ref)) {
    await showGuestLoginDialog(context);
    return;
  }

  ref.read(tabSwitchRequestProvider.notifier).state = tab;
  Navigator.of(context).popUntil((route) => route.isFirst);
}
