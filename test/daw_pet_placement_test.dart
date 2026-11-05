import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mixroom/helpers/daw_pet_placement.dart';

void main() {
  test('pet stays inside resized windows and outside chat and popups', () {
    for (final size in [
      const Size(1180, 720),
      const Size(1360, 820),
      const Size(2560, 1440),
    ]) {
      final bounds = Rect.fromLTWH(12, 80, size.width - 24, size.height - 160);
      final chat = Rect.fromLTWH(
        (size.width - 760) / 2,
        size.height - 600,
        760,
        500,
      );
      final settings = const Rect.fromLTWH(12, 80, 340, 300);
      final pet = dawPetPlacement(
        bounds: bounds,
        size: const Size(264, 212),
        obstacles: [chat, settings],
      );
      if (pet != null) {
        expect(bounds.contains(pet.topLeft), isTrue);
        expect(pet.right, lessThanOrEqualTo(bounds.right));
        expect(pet.bottom, lessThanOrEqualTo(bounds.bottom));
        expect(pet.overlaps(chat.inflate(12)), isFalse);
        expect(pet.overlaps(settings.inflate(12)), isFalse);
      } else {
        // A tall chat can occupy the entire central lane on a small desktop.
        expect(
          dawPetPlacement(
            bounds: bounds,
            size: const Size(88, 88),
            obstacles: [chat, settings],
          ),
          isNotNull,
        );
      }
    }
  });

  test(
    'drag position is respected, clamped and moved away from a new popup',
    () {
      const bounds = Rect.fromLTWH(10, 10, 1000, 600);
      const size = Size(264, 212);
      final dragged = dawPetPlacement(
        bounds: bounds,
        size: size,
        obstacles: [],
        preferredOrigin: const Offset(100, 150),
      );
      expect(dragged!.topLeft, const Offset(100, 150));
      final resized = dawPetPlacement(
        bounds: bounds,
        size: size,
        obstacles: [],
        preferredOrigin: const Offset(9999, 9999),
      );
      expect(resized!.bottomRight, bounds.bottomRight);
      final moved = dawPetPlacement(
        bounds: bounds,
        size: size,
        obstacles: [dragged],
        preferredOrigin: dragged.topLeft,
      );
      expect(moved, isNotNull);
      expect(moved!.overlaps(dragged.inflate(12)), isFalse);
    },
  );

  test('no clear slot hides the pet instead of covering a modal', () {
    const bounds = Rect.fromLTWH(0, 0, 300, 200);
    expect(
      dawPetPlacement(
        bounds: bounds,
        size: const Size(88, 88),
        obstacles: [bounds],
      ),
      isNull,
    );
    expect(
      dawPetPlacement(
        bounds: bounds,
        size: const Size(400, 400),
        obstacles: [],
      ),
      isNull,
    );
  });
}
