import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_provider.dart';
import '../screen/auth/login_screen.dart';
import 'app_dialog.dart';

/// 로그인하지 않은 비회원이면 true.
bool isGuestUser(WidgetRef ref) => ref.read(authStateProvider).user == null;

/// 회원 전용 기능을 비회원이 눌렀을 때 띄우는 로그인 안내 다이얼로그.
/// "로그인하기"를 누르면 로그인 화면으로 이동한다.
/// 사용: `if (isGuestUser(ref)) { await showGuestLoginDialog(context); return; }`
Future<void> showGuestLoginDialog(BuildContext context) async {
  final goLogin = await showTwoButtonDialog(
    context,
    content: '회원에게만 제공되는 기능입니다.\n로그인 하시겠습니까?',
    primaryLabel: '로그인하기',
    secondaryLabel: '취소',
  );
  if (goLogin == true && context.mounted) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const LoginScreen()));
  }
}
