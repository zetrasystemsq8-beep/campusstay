import 'dart:convert';

import 'package:flutter/material.dart';
import '../../core/app_keys.dart';
import '../../data/models.dart';
import '../landlord/viewing_requests_screen.dart';
import '../messages/messages_screen.dart';
import '../profile/profile_settings_screens.dart';
import '../property/property_detail_screen.dart';
import '../property/reviews_widgets.dart';

/// A notification's details travel as text, so a tap can be turned back into "open this screen".
String encodePushPayload(Map<String, dynamic> data) => jsonEncode(data);

Map<String, dynamic> decodePushPayload(String? text) {
  if (text == null || text.isEmpty) return {};
  try {
    final v = jsonDecode(text);
    return v is Map ? Map<String, dynamic>.from(v) : {};
  } catch (_) {
    return {}; // an unreadable payload just opens the notifications list
  }
}

enum PushTarget { message, viewingRequest, viewingUpdate, listing, review, other }

/// What a notification is about, from the "type" the server put in it.
PushTarget pushTargetOf(Map<String, dynamic> data) => switch (data['type']) {
      'message' => PushTarget.message,
      'viewing_request' => PushTarget.viewingRequest,
      'viewing_update' => PushTarget.viewingUpdate,
      'listing' => PushTarget.listing,
      'review' => PushTarget.review,
      _ => PushTarget.other,
    };

/// Opens the right screen for a tapped notification. If it cannot tell, it opens the notifications list.
void openFromPush(Map<String, dynamic> data) {
  final nav = appNavigatorKey.currentState;
  if (nav == null) return;
  final propertyId = data['property_id'] as String?;
  final Widget page;
  switch (pushTargetOf(data)) {
    case PushTarget.message:
      final id = data['conversation_id'] as String?;
      page = id == null
          ? const NotificationsScreen()
          : ThreadScreen(conversation: Conversation(id, (data['title'] as String?) ?? 'Conversation', data['other_user_id'] as String?));
    case PushTarget.viewingRequest:
      page = const ViewingRequestsScreen();
    case PushTarget.viewingUpdate:
      page = propertyId == null ? const NotificationsScreen() : PropertyDetailScreen(propertyId: propertyId);
    case PushTarget.review:
      page = propertyId == null ? const NotificationsScreen() : ReviewsScreen(propertyId: propertyId, title: 'Reviews of ${(data['title'] as String?) ?? 'your listing'}');
    case PushTarget.listing:
    case PushTarget.other:
      page = const NotificationsScreen();
  }
  nav.push(MaterialPageRoute(builder: (_) => page));
}
