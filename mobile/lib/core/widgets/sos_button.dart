import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class SosButton extends StatelessWidget {
  final VoidCallback onPressed;

  const SosButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Send SOS alert to your circle',
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          width: 84,
          height: 84,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppTokens.background,
            border: Border.all(color: AppTokens.sosRed, width: 3),
            boxShadow: const [
              BoxShadow(color: AppTokens.shadow, offset: Offset(0, 6), blurRadius: 16),
            ],
          ),
          child: Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: AppTokens.sosRed,
            ),
            alignment: Alignment.center,
            child: const Text(
              'SOS',
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
