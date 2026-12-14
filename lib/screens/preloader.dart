import 'package:flutter/material.dart';

/// Прелоадер поверх контента во время чтения/записи настроек.
/// Показывает картинку мопса (assets/loader.jpg) с лёгкой анимацией парения.
class Preloader extends StatefulWidget {
  final String label;
  const Preloader({super.key, required this.label});

  @override
  State<Preloader> createState() => _PreloaderState();
}

class _PreloaderState extends State<Preloader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);
  late final Animation<double> _up = Tween(begin: 0.0, end: -12.0)
      .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black54,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _up,
                builder: (context, _) => Transform.translate(
                  offset: Offset(0, _up.value),
                  child: ClipOval(
                    child: Image.asset(
                      'assets/loader.jpg',
                      width: 120,
                      height: 120,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                widget.label.isEmpty ? 'Пожалуйста, подождите…' : widget.label,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
    );
  }
}