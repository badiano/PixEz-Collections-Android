part of 'home_recommendations.dart';

class TopicAdjustment {
  const TopicAdjustment(this.label, this.more, this.until);
  final String label;
  final bool more;
  final DateTime until;

  // Exploration remains independent of positive boosts. Cooldowns apply
  // in both lanes, but never remove the last available candidate.
  double weight(bool explore) =>
      more ? (explore ? 0 : 10) : (explore ? -7 : -28);
}

typedef FeedStats = ({
  int count,
  int adjacent,
  int repeats,
  int topics,
  int saves,
  int exploration,
});

/// Keep only the first 100 loaded works from this refresh in memory.
/// Their bookmark flag can change after a successful save or undo.
class FeedComparison {
  final _works = <Illusts>[];
  final _topics = <String>{};
  int _adjacent = 0, _repeats = 0, _explored = 0;
  FeedStats? previous;

  FeedStats get current => (
    count: _works.length,
    adjacent: _adjacent,
    repeats: _repeats,
    topics: _topics.length,
    saves: _works.where((w) => w.isBookmarked).length,
    exploration: _explored,
  );

  void start({bool reset = false}) {
    if (reset) {
      previous = null;
    } else if (_works.isNotEmpty) {
      previous = current;
    }
    _works.clear();
    _topics.clear();
    _adjacent = _repeats = _explored = 0;
  }

  void record(List<Illusts> works, HomeInterests profile, Map<int, int> seen) {
    for (final work in works) {
      if (_works.length >= 100) break;
      if (_works.lastOrNull?.user.id == work.user.id) _adjacent++;
      if (seen.containsKey(work.id)) _repeats++;
      if (profile._discovered.contains(work.id)) _explored++;
      _topics.addAll(profile._workKeys(work).where(HomeInterests.specific));
      _works.add(work);
    }
  }
}
