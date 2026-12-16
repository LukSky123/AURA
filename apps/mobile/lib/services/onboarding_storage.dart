import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../domain.dart';

class OnboardingStorage {
  static const String keyCompleted = 'has_completed_onboarding';
  static const String keyContacts = 'saved_emergency_contacts';
  static const String keyUserName = 'user_profile_name';
  static const String keyDistressTemplate = 'custom_distress_template';

  static Future<String> getUserName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyUserName) ?? 'User';
  }

  static Future<void> saveUserName(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyUserName, name.trim());
  }

  static Future<String?> getCustomDistressTemplate() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyDistressTemplate);
  }

  static Future<void> saveCustomDistressTemplate(String template) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyDistressTemplate, template.trim());
  }

  static Future<bool> hasCompletedOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(keyCompleted) ?? false;
  }

  static Future<void> setCompletedOnboarding(bool completed) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(keyCompleted, completed);
  }

  static Future<void> saveContacts(List<TrustedContact> contacts) async {
    final prefs = await SharedPreferences.getInstance();
    final jsonList = contacts.map((c) => {
      'id': c.id,
      'name': c.name,
      'phone': c.phone,
    }).toList();
    await prefs.setString(keyContacts, jsonEncode(jsonList));
  }

  static Future<List<TrustedContact>> loadContacts() async {
    final prefs = await SharedPreferences.getInstance();
    final str = prefs.getString(keyContacts);
    if (str == null || str.isEmpty) {
      return const [];
    }
    try {
      final decoded = jsonDecode(str) as List;
      return decoded.map((item) {
        final m = item as Map<String, dynamic>;
        return TrustedContact(
          id: m['id'] as String? ?? '',
          name: m['name'] as String? ?? '',
          phone: m['phone'] as String? ?? '',
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  static const keyOnboardingPage = 'aura_onboarding_page';

  /// Setup step to resume at if Android restarts AURA mid-setup.
  static Future<int> getOnboardingPage() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(keyOnboardingPage) ?? 0;
  }

  static Future<void> saveOnboardingPage(int page) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(keyOnboardingPage, page);
  }

  static Future<void> resetOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyCompleted);
  }
}
