import 'package:flutter/material.dart';
import 'package:health_tribe_app/core/orchestration/app_entry_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:health_tribe_app/core/providers/app_providers.dart';
import 'package:health_tribe_app/app/scaffold/bottomnavigation.dart';
import 'package:health_tribe_app/features/auth/presentation/auth_switch_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:health_tribe_app/features/health_vitals/presentation/screens/goals_onboarding_page.dart';
import 'package:health_tribe_app/features/auth/screens/forgot_password_page.dart';
import 'package:health_tribe_app/features/auth/screens/phone_login_page.dart';
import 'package:health_tribe_app/features/auth/screens/signup_page.dart';
import 'package:health_tribe_app/features/auth/screens/usernamepage.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _obscurePassword = true;

  void _togglePasswordVisibility() {
    setState(() => _obscurePassword = !_obscurePassword);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final auth = ref.read(authProvider);
      final authFlow = ref.read(authFlowOrchestratorProvider);
      final route = await authFlow.resolveStartupRoute(auth);
      if (!mounted || route == AppEntryRoute.phoneLogin) {
        return;
      }
      _navigateToRoute(route);
    });
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_isLoading) return;
    FocusScope.of(context).unfocus();

    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    setState(() => _isLoading = true);
    try {
      final auth = ref.read(authProvider);
      final authFlow = ref.read(authFlowOrchestratorProvider);
      final result = await authFlow.loginWithEmail(
        auth,
        email: email,
        password: password,
      );

      if (!mounted) return;

      if (result.success && result.nextRoute != null) {
        _navigateToRoute(result.nextRoute!);
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.errorMessage ?? 'Login failed.')),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _navigateToRoute(AppEntryRoute route) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (pageContext) {
          switch (route) {
            case AppEntryRoute.home:
              return const AuthSwitchGate();
            case AppEntryRoute.phoneLogin:
              return const PhoneLoginPage();
            case AppEntryRoute.username:
              final auth = ref.read(authProvider);
              return UsernamePage(
                initialName: auth.profileName,
                onConfirm: (name) async {
                  final profileResponse = await auth.updateProfileDetails(
                    fullName: name.trim(),
                  );
                  if (!pageContext.mounted) return;

                  if (!profileResponse.success) {
                    ScaffoldMessenger.of(pageContext).showSnackBar(
                      SnackBar(
                        content: Text(
                          profileResponse.error ??
                              'Failed to update profile name.',
                        ),
                      ),
                    );
                    return;
                  }

                  Navigator.pushReplacement(
                    pageContext,
                    MaterialPageRoute(
                      builder: (_) => const AuthSwitchGate(),
                    ),
                  );
                },
              );
          }
        },
      ),
    );
  }

  Widget _inputField({
    required String hint,
    required TextEditingController controller,
    bool isPassword = false,
    TextInputType keyboardType = TextInputType.text,
    TextInputAction textInputAction = TextInputAction.next,
  }) {
    return Container(
      height: 56,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.centerLeft,
      child: TextField(
        controller: controller,
        obscureText: isPassword && _obscurePassword,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        enableSuggestions: !isPassword,
        autocorrect: !isPassword,
        onSubmitted: isPassword ? (_) => _login() : null,
        decoration: InputDecoration(
          hintText: hint,
          border: InputBorder.none,
          suffixIcon: isPassword
              ? IconButton(
                  onPressed: _togglePasswordVisibility,
                  tooltip: _obscurePassword
                      ? 'Show password'
                      : 'Hide password',
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                )
              : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const SizedBox(height: 80),
                const Text(
                  'Login',
                  style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 30),
                Container(
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(30),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFF16A34A),
                            borderRadius: BorderRadius.circular(30),
                          ),
                          alignment: Alignment.center,
                          child: const Text(
                            'Login',
                            style: TextStyle(color: Colors.white, fontSize: 16),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            Navigator.pushReplacement(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SignUpPage(),
                              ),
                            );
                          },
                          child: const Center(
                            child: Text(
                              'Sign-up',
                              style: TextStyle(
                                color: Colors.grey,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 30),
                _inputField(
                  hint: 'Email',
                  controller: _emailController,
                  keyboardType: TextInputType.emailAddress,
                ),
                _inputField(
                  hint: 'Password',
                  controller: _passwordController,
                  isPassword: true,
                  textInputAction: TextInputAction.done,
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const ForgotPasswordPage(),
                        ),
                      );
                    },
                    child: const Text(
                      'Forgot your password?',
                      style: TextStyle(color: Color(0xFF16A34A)),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 55),
                      backgroundColor: const Color(0xFF16A34A),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    onPressed: _isLoading ? null : _login,
                    child: _isLoading
                        ? const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Continue',
                            style: TextStyle(color: Colors.white, fontSize: 18),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PhoneLoginPage()),
                    );
                  },
                  child: const Text(
                    'Use phone OTP instead',
                    style: TextStyle(color: Color(0xFF16A34A)),
                  ),
                ),
                const SizedBox(height: 25),
                TextButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SignUpPage()),
                    );
                  },
                  child: const Text(
                    'Create new account',
                    style: TextStyle(color: Colors.black),
                  ),
                ),
                const SizedBox(height: 15),
                const Text(
                  'Or continue with',
                  style: TextStyle(color: Color(0xFF16A34A)),
                ),
                const SizedBox(height: 15),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Icon(
                      Icons.facebook_outlined,
                      size: 32,
                      color: Colors.blueAccent,
                    ),
                    Icon(Icons.g_mobiledata_outlined, size: 36),
                    Icon(Icons.apple_rounded, size: 32, color: Colors.black),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
