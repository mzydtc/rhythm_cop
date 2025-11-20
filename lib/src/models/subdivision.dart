enum Subdivision {
  quarter(label: '四分音符', factor: 1.0),
  eighth(label: '八分音符', factor: 0.5),
  sixteenth(label: '十六分音符', factor: 0.25),
  triplet(label: '三连音', factor: 2 / 3),
  sextuplet(label: '六连音', factor: 1 / 3);

  const Subdivision({required this.label, required this.factor});

  final String label;
  final double factor;
}
