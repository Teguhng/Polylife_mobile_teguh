import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/ai_chat_service.dart';

final aiPlanNameProvider = FutureProvider.autoDispose.family<String?, int>((
  ref,
  userId,
) async {
  final entitlement = await AiChatService().entitlement();
  final name = entitlement?['plan_name'];
  return name is String && name.trim().isNotEmpty ? name.trim() : null;
});
