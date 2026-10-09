import 'package:flutter/material.dart';

import 'features/subject/subject_list_screen.dart';
import 'features/subject/subject_repository.dart';
import 'features/subject/subject_sample_data.dart';

void main() {
  runApp(
    NexusApp(
      // DB接続が決まるまではメモリ上のサンプルデータで動かす
      subjectRepository: InMemorySubjectRepository(seed: sampleSubjects),
    ),
  );
}

class NexusApp extends StatelessWidget {
  const NexusApp({super.key, required this.subjectRepository});

  final SubjectRepository subjectRepository;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NEXUS',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: SubjectListScreen(repository: subjectRepository),
    );
  }
}
