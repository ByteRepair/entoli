import "package:entoli_core/model/sync/settings_merge.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  MergedSettings mergeBoth(
    SyncedItems local,
    SyncedItems remote, {
    SyncedItems? agreed,
    MergeBase? base,
    bool localWins = true,
  }) {
    final actualBase = base ?? (agreed == null ? null : MergeBase.of(agreed));
    final here = mergeSettings(
      local: local,
      remote: remote,
      base: actualBase,
      localWins: localWins,
    );
    // The other device, merging the same two from its side, reaches the
    // same items.
    final there = mergeSettings(
      local: remote,
      remote: local,
      base: actualBase,
      localWins: !localWins,
    );
    expect(
      sameItems(here.items, there.items),
      isTrue,
      reason: "$here vs $there",
    );
    expect(here.replaced, there.replaced);
    return here;
  }

  SyncedItems merge(
    SyncedItems local,
    SyncedItems remote, {
    SyncedItems? agreed,
    MergeBase? base,
    bool localWins = true,
  }) => mergeBoth(
    local,
    remote,
    agreed: agreed,
    base: base,
    localWins: localWins,
  ).items;

  group("names stay unique", () {
    // Each device added Ollama Cloud for itself, under an id of its own.
    final here = {
      "provider:mine": {"name": "Ollama Cloud", "key": "k-here"},
      "provider:a": {"name": "A"},
    };
    final there = {
      "provider:theirs": {"name": "ollama cloud ", "key": "k-there"},
      "provider:b": {"name": "B"},
    };

    test("the winner's of two sharing a name stays", () {
      expect(merge(here, there), {
        "provider:mine": {"name": "Ollama Cloud", "key": "k-here"},
        "provider:a": {"name": "A"},
        "provider:b": {"name": "B"},
      });
      expect(merge(here, there, localWins: false).keys, {
        "provider:theirs",
        "provider:a",
        "provider:b",
      });
    });

    test("a rename is the same provider, synced by its id", () {
      final agreed = {
        "provider:x": {"name": "Work"},
      };
      expect(
        merge(
          {
            "provider:x": {"name": "Work"},
          },
          {
            "provider:x": {"name": "University"},
          },
          agreed: agreed,
        ),
        {
          "provider:x": {"name": "University"},
        },
      );
    });

    test("of two renamed onto one name, the winner's own stays", () {
      final agreed = {
        "provider:x": {"name": "Home"},
        "provider:y": {"name": "Work"},
      };
      // The winner renamed y to Lab; the loser renamed x to Lab.
      final winner = {
        "provider:x": {"name": "Home"},
        "provider:y": {"name": "Lab"},
      };
      final loser = {
        "provider:x": {"name": "Lab"},
        "provider:y": {"name": "Work"},
      };
      final merged = mergeBoth(winner, loser, agreed: agreed);
      expect(merged.items, {
        "provider:y": {"name": "Lab"},
      });
      expect(merged.replaced, {"x": "y"});
    });
  });

  group("a first sync", () {
    test("keeps an item only one side has", () {
      expect(
        merge(
          {
            "provider:a": {"name": "A"},
          },
          {
            "provider:b": {"name": "B"},
          },
        ),
        {
          "provider:a": {"name": "A"},
          "provider:b": {"name": "B"},
        },
      );
    });

    test("takes an item both have whole from the winner", () {
      final local = {
        SyncedProfile.item: {"name": "Ann", "profession": "nurse"},
      };
      final remote = {
        SyncedProfile.item: {"name": "Bob", "religion": "none"},
      };
      expect(
        merge(local, remote)[SyncedProfile.item],
        local[SyncedProfile.item],
      );
      expect(
        merge(local, remote, localWins: false)[SyncedProfile.item],
        remote[SyncedProfile.item],
      );
    });
  });

  group("after agreeing", () {
    final agreed = {
      SyncedProfile.item: {"name": "Ann", "profession": "nurse"},
      "provider:a": {"name": "A", "key": "k1"},
    };

    test("keeps the one side's edit of a field", () {
      final merged = merge(
        {
          SyncedProfile.item: {"name": "Ann", "profession": "doctor"},
          "provider:a": {"name": "A", "key": "k1"},
        },
        agreed,
        agreed: agreed,
        localWins: false,
      );
      expect(merged[SyncedProfile.item], {
        "name": "Ann",
        "profession": "doctor",
      });
    });

    test("merges edits of different fields", () {
      final merged = merge(
        {
          SyncedProfile.item: {"name": "Ann", "profession": "doctor"},
          "provider:a": {"name": "A", "key": "k1"},
        },
        {
          SyncedProfile.item: {"name": "Anna", "profession": "nurse"},
          "provider:a": {"name": "A", "key": "k2"},
        },
        agreed: agreed,
      );
      expect(merged[SyncedProfile.item], {
        "name": "Anna",
        "profession": "doctor",
      });
      expect(merged["provider:a"], {"name": "A", "key": "k2"});
    });

    test("gives a field both changed to the winner", () {
      final local = {
        ...agreed,
        SyncedProfile.item: {"name": "Ann", "profession": "doctor"},
      };
      final remote = {
        ...agreed,
        SyncedProfile.item: {"name": "Ann", "profession": "pilot"},
      };
      expect(
        merge(local, remote, agreed: agreed)[SyncedProfile.item]!["profession"],
        "doctor",
      );
      expect(
        merge(
          local,
          remote,
          agreed: agreed,
          localWins: false,
        )[SyncedProfile.item]!["profession"],
        "pilot",
      );
    });

    test("drops a field one side cleared", () {
      final merged = merge(
        {
          ...agreed,
          SyncedProfile.item: {"name": "Ann"},
        },
        agreed,
        agreed: agreed,
      );
      expect(merged[SyncedProfile.item], {"name": "Ann"});
    });

    test("drops an item one side removed and the other left alone", () {
      final merged = merge(
        {SyncedProfile.item: agreed[SyncedProfile.item]!},
        agreed,
        agreed: agreed,
        localWins: false,
      );
      expect(merged["provider:a"], isNull);
    });

    test("an item removed against an edit is the winner's", () {
      final edited = {
        ...agreed,
        "provider:a": {"name": "A", "key": "k2"},
      };
      final removed = {SyncedProfile.item: agreed[SyncedProfile.item]!};
      expect(
        merge(edited, removed, agreed: agreed)["provider:a"],
        edited["provider:a"],
      );
      expect(
        merge(edited, removed, agreed: agreed, localWins: false)["provider:a"],
        isNull,
      );
    });

    test("keeps an item added since on one side", () {
      final merged = merge(
        {
          ...agreed,
          "provider:b": {"name": "B"},
        },
        agreed,
        agreed: agreed,
        localWins: false,
      );
      expect(merged["provider:b"], {"name": "B"});
    });
  });

  group("hand-added models", () {
    Map<String, Object?> provider(Map<String, Object?> models) => {
      "name": "Example",
      "customModels": models,
    };
    Map<String, Object?> model(String name) => {"name": name};
    Map<String, Object?>? modelsOf(Map<String, Object?> provider) =>
        provider["customModels"] as Map<String, Object?>?;
    Set<Object?> modelIds(Map<String, Object?> provider) =>
        modelsOf(provider)?.keys.toSet() ?? const {};
    final agreed = {
      "provider:a": provider({"mine": model("Mine")}),
    };
    MergeBase oldBase() => MergeBase({
      "provider:a": {
        "name": MergeBase.hashOf("Example"),
        "customModels": MergeBase.hashOf({"mine": model("Mine")}),
      },
    });

    test("a first sync keeps models added on either side", () {
      final local = {
        "provider:a": provider({
          "mine": model("Mine"),
          "local": model("Local"),
        }),
      };
      final remote = {
        "provider:a": provider({
          "mine": model("Mine"),
          "remote": model("Remote"),
        }),
      };
      expect(modelIds(merge(local, remote)["provider:a"]!), {
        "mine",
        "local",
        "remote",
      });
      expect(modelIds(merge(local, remote, localWins: false)["provider:a"]!), {
        "mine",
        "local",
        "remote",
      });
    });

    test("a first sync gives a model both changed to the winner", () {
      final local = {
        "provider:a": provider({"mine": model("Local")}),
      };
      final remote = {
        "provider:a": provider({"mine": model("Remote")}),
      };
      expect(
        modelsOf(merge(local, remote)["provider:a"]!)!["mine"],
        model("Local"),
      );
      expect(
        modelsOf(
          merge(local, remote, localWins: false)["provider:a"]!,
        )!["mine"],
        model("Remote"),
      );
    });

    test("models added on either side are both kept", () {
      final local = {
        "provider:a": provider({
          "mine": model("Mine"),
          "local": model("Local"),
        }),
      };
      final remote = {
        "provider:a": provider({
          "mine": model("Mine"),
          "remote": model("Remote"),
        }),
      };
      final merged = merge(local, remote, agreed: agreed);
      expect(modelIds(merged["provider:a"]!), {"mine", "local", "remote"});
    });

    test("an edit and an addition on opposite sides are both kept", () {
      final local = {
        "provider:a": provider({"mine": model("Mine edited")}),
      };
      final remote = {
        "provider:a": provider({
          "mine": model("Mine"),
          "remote": model("Remote"),
        }),
      };
      final merged = merge(local, remote, agreed: agreed, localWins: false);
      expect(modelIds(merged["provider:a"]!), {"mine", "remote"});
      expect(modelsOf(merged["provider:a"]!)!["mine"], model("Mine edited"));
    });

    test("both editing the same model gives it to the winner", () {
      final local = {
        "provider:a": provider({"mine": model("Local")}),
      };
      final remote = {
        "provider:a": provider({"mine": model("Remote")}),
      };
      expect(
        modelsOf(merge(local, remote, agreed: agreed)["provider:a"]!)!["mine"],
        model("Local"),
      );
      expect(
        modelsOf(
          merge(local, remote, agreed: agreed, localWins: false)["provider:a"]!,
        )!["mine"],
        model("Remote"),
      );
    });

    test("removing a model leaves it gone where the other side kept it", () {
      final merged = merge(
        {"provider:a": provider({})},
        agreed,
        agreed: agreed,
      );
      expect(modelsOf(merged["provider:a"]!), isNull);
    });

    test("a removal against an edit is the winner's to keep or drop", () {
      final removed = {"provider:a": provider({})};
      final edited = {
        "provider:a": provider({"mine": model("Edited")}),
      };
      expect(
        modelsOf(merge(removed, edited, agreed: agreed)["provider:a"]!),
        isNull,
      );
      expect(
        modelsOf(
          merge(
            removed,
            edited,
            agreed: agreed,
            localWins: false,
          )["provider:a"]!,
        )!["mine"],
        model("Edited"),
      );
    });

    test(
      "a base from before per-model hashes keeps the old whole-field rule",
      () {
        final local = {
          "provider:a": provider({
            "mine": model("Mine"),
            "local": model("Local"),
          }),
        };
        final remote = {
          "provider:a": provider({
            "mine": model("Mine"),
            "remote": model("Remote"),
          }),
        };
        final merged = merge(local, remote, base: oldBase(), localWins: true);
        expect(modelIds(merged["provider:a"]!), {"mine", "local"});
      },
    );

    test("an old base still sees an untouched provider as removed", () {
      final present = {
        "provider:a": provider({"mine": model("Mine")}),
      };
      for (final localWins in [true, false]) {
        final merged = merge(
          const {},
          present,
          base: oldBase(),
          localWins: localWins,
        );
        expect(merged["provider:a"], isNull);
      }
    });

    test("an old base agrees with the provider it records", () {
      expect(
        oldBase().agrees({
          "provider:a": provider({"mine": model("Mine")}),
        }),
        isTrue,
      );
      expect(
        oldBase().agrees({
          "provider:a": provider({"mine": model("Edited")}),
        }),
        isFalse,
      );
    });
  });

  test("a base holds hashes, not the values", () {
    final base = MergeBase.of({
      "provider:a": {"key": "sk-secret"},
    });
    expect("${base.toJson()}", isNot(contains("sk-secret")));
    expect(MergeBase.fromJson(base.toJson())!.items, base.items);
  });

  test("the later precedence wins, the same on both sides", () {
    final early = SyncPrecedence(winner: "a", decidedAt: DateTime.utc(2026));
    final late = SyncPrecedence(winner: null, decidedAt: DateTime.utc(2027));
    expect(SyncPrecedence.later(early, late), late);
    expect(SyncPrecedence.later(late, early), late);
    expect(SyncPrecedence.later(null, early), early);
    final tie = SyncPrecedence(winner: "b", decidedAt: DateTime.utc(2026));
    expect(SyncPrecedence.later(early, tie), SyncPrecedence.later(tie, early));
    expect(SyncPrecedence.fromJson(late.toJson()), late);
  });
}
