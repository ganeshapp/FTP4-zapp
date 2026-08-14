import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _cyan = Color(0xFF22D3EE);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(title: const Text('About')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(flex: 2),

              // App icon
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  color: _cyan.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Icon(
                  Icons.pedal_bike,
                  color: _cyan,
                  size: 44,
                ),
              ),
              const SizedBox(height: 24),

              // Title
              Text(
                'FTP4',
                style: GoogleFonts.inter(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),

              // Tagline
              Text(
                'Indoor Cycling Zapp',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w400,
                  color: Colors.white54,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'v1.1.1',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: Colors.white24,
                ),
              ),

              const Spacer(),

              // Description
              Text(
                'A lightweight app for smart-trainer riders. '
                'Drive ERG workouts from structured power files, feel real '
                'gradients on GPX free rides, or just ride and record — '
                'then save the ride as a TCX file and take it anywhere.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w400,
                  color: Colors.white38,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 16),

              // Feature bullets
              const _FeatureRow(
                icon: Icons.bolt,
                text: 'ERG workouts with power targets and ramps',
              ),
              const SizedBox(height: 8),
              const _FeatureRow(
                icon: Icons.terrain,
                text: 'Simulated gradients from GPX routes',
              ),
              const SizedBox(height: 8),
              const _FeatureRow(
                icon: Icons.pedal_bike,
                text: 'Just Ride recording with zero control',
              ),

              const Spacer(),

              // Links
              const _LinkButton(
                icon: Icons.route,
                label: 'Workout Builder',
                url: 'https://www.gapp.in/FTP4/',
              ),
              const SizedBox(height: 12),
              const _LinkButton(
                icon: Icons.code,
                label: 'Created by gapp.in',
                url: 'https://www.gapp.in',
              ),

              const Spacer(flex: 2),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _FeatureRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: 16, color: AboutScreen._cyan.withValues(alpha: 0.7)),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            text,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: Colors.white54,
            ),
          ),
        ),
      ],
    );
  }
}

class _LinkButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final String url;

  const _LinkButton({
    required this.icon,
    required this.label,
    required this.url,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton.icon(
        onPressed: () => launchUrl(
          Uri.parse(url),
          mode: LaunchMode.externalApplication,
        ),
        icon: Icon(icon, size: 18),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white70,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
