module kit_fuzzy_test @test;
import kit_candidates, std::collections::list;

fn void empty_and_whitespace_queries_match_without_positions() {
	List{sz} pos;
	pos.init(mem);
	defer pos.free();
	pos.push(99);

	kit_candidates::FuzzyMatch m = kit_candidates::fuzzy_match("", "src/main.c3", &pos);
	test::@check(m.matched);
	test::eq(m.score, 0);
	test::eq(pos.len(), 0);

	kit_candidates::FuzzyMatch ws = kit_candidates::fuzzy_match("   \t ", "src/main.c3", &pos);
	test::@check(ws.matched);
	test::eq(ws.score, 0);
	test::eq(pos.len(), 0);
}

fn void non_subsequence_does_not_match() {
	List{sz} pos;
	pos.init(mem);
	defer pos.free();

	test::@check(!kit_candidates::fuzzy_match("xyz", "src/main.c3", &pos).matched);
	test::eq(pos.len(), 0);
	test::@check(!kit_candidates::fuzzy_match("src/main.c3x", "src/main.c3").matched);
	test::@check(!kit_candidates::fuzzy_match("ba", "ab").matched);
}

fn void fuzzy_match_prefers_path_and_word_boundaries_over_mid_word() {
	List{sz} pos;
	pos.init(mem);
	defer pos.free();

	// "main" in "src/domain/main.c3" should pick "/main" (11..14), not "do[main]" (6..9)
	kit_candidates::FuzzyMatch m = kit_candidates::fuzzy_match("main", "src/domain/main.c3", &pos);
	test::@check(m.matched);
	test::eq(pos.len(), 4);
	test::eq(pos[0], 11);
	test::eq(pos[1], 12);
	test::eq(pos[2], 13);
	test::eq(pos[3], 14);

	// consecutive match beats scattered match, and shorter exact path beats deeper path
	kit_candidates::FuzzyMatch short_path = kit_candidates::fuzzy_match("main", "src/main.c3");
	kit_candidates::FuzzyMatch deep_path = kit_candidates::fuzzy_match("main", "src/domain/main.c3");
	kit_candidates::FuzzyMatch scattered = kit_candidates::fuzzy_match("main", "src/m_a_i_n.c3");
	test::@check(short_path.matched && deep_path.matched && scattered.matched);
	test::@check(short_path.score > deep_path.score);
	test::@check(deep_path.score > scattered.score);
}

fn void fuzzy_match_ignores_spaces_and_scores_camel_case_and_initials() {
	List{sz} pos;
	pos.init(mem);
	defer pos.free();

	// space-separated query tokens match across path separators and spaces
	kit_candidates::FuzzyMatch cmd = kit_candidates::fuzzy_match("save as", "File: Save As", &pos);
	test::@check(cmd.matched);
	test::eq(pos.len(), 6);
	test::eq(pos[0], 6); // 'S'
	test::eq(pos[4], 11); // 'A'

	kit_candidates::FuzzyMatch path_match = kit_candidates::fuzzy_match("src ws", "src/workspace.c3");
	test::@check(path_match.matched);

	// camelCase boundary scores higher than mid-word match
	kit_candidates::FuzzyMatch camel = kit_candidates::fuzzy_match("ft", "FileTree");
	kit_candidates::FuzzyMatch mid = kit_candidates::fuzzy_match("ft", "flat");
	test::@check(camel.matched && mid.matched);
	test::@check(camel.score > mid.score);
}

fn void fuzzy_rank_orders_by_relevance_and_preserves_order_for_empty_query() {
	String[] items = {
		"docs/roadmap.md",
		"src/domain/main.c3",
		"src/main.c3",
		"src/workspace.c3",
		"test/main_helper.c3",
	};
	List{kit_candidates::FuzzyRank} ranks;
	ranks.init(mem);
	defer ranks.free();

	kit_candidates::fuzzy_rank("", items, &ranks);
	test::eq(ranks.len(), items.len);
	for (sz i = 0; i < items.len; i++) test::eq(ranks[i].index, i);

	kit_candidates::fuzzy_rank("main", items, &ranks);
	test::eq(ranks.len(), 3);
	test::eq(ranks[0].index, 2); // src/main.c3
	test::eq(ranks[1].index, 1); // src/domain/main.c3
	test::eq(ranks[2].index, 4); // test/main_helper.c3
}
