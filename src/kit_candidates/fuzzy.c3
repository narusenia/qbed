// Reusable case-insensitive fuzzy subsequence matcher and ranker, independent of application types.
module kit_candidates;
import std::collections::list, std::math, std::sort;

<* Result of matching a fuzzy query against a candidate string. *>
struct FuzzyMatch {
	bool matched;
	int score; // higher is better; 0 when the query is empty
}

<* One candidate that matched a query, ordered by `fuzzy_rank`. *>
struct FuzzyRank {
	sz index; // index in the input candidate slice
	int score;
}

const int FUZZY_BASE @private = 10;
const int FUZZY_CONSECUTIVE @private = 15;
const int FUZZY_PATH_BOUNDARY @private = 20;
const int FUZZY_START_BOUNDARY @private = 16;
const int FUZZY_WORD_BOUNDARY @private = 14;
const int FUZZY_CAMEL_BOUNDARY @private = 12;
const int FUZZY_BASENAME_BONUS @private = 4;
const int FUZZY_EXACT_CASE @private = 2;
const int FUZZY_GAP_START @private = 3;
const int FUZZY_GAP_EXTEND @private = 1;
const int FUZZY_LEAD_PENALTY_CAP @private = 12;
const int FUZZY_NEG_INF @private = -1_000_000_000;
const sz FUZZY_DP_LIMIT @private = 16384;

<*
 Match `query` as a case-insensitive ordered subsequence of `candidate`, ignoring ASCII whitespace in `query`.
 Higher scores favor path and word boundaries, camelCase transitions, consecutive runs, basename matches, and shorter
 candidates. When `positions` is non-null, it is cleared and filled with the ascending byte offsets of the matched
 characters in `candidate`.
*>
fn FuzzyMatch fuzzy_match(String query, String candidate, List{sz}* positions = null) {
	if (positions) positions.clear();
	@pool() {
		String clean = strip_query_space(query);
		if (!clean.len) return { .matched = true, .score = 0 };
		if (clean.len > candidate.len || !is_subsequence(clean, candidate)) return { .matched = false };

		if (clean.len * candidate.len <= FUZZY_DP_LIMIT) {
			return dp_match(clean, candidate, positions);
		}
		return greedy_match(clean, candidate, positions);
	};
}

<*
 Filter `candidates` against `query` and append matching entries to `out` (cleared first). Non-empty queries are sorted
 by descending score, then shorter candidate length, then original index; empty queries keep the original order.
*>
fn void fuzzy_rank(String query, String[] candidates, List{FuzzyRank}* out) {
	out.clear();
	@pool() {
		String clean = strip_query_space(query);
		if (!clean.len) {
			for (sz i = 0; i < candidates.len; i++) out.push({ .index = i, .score = 0 });
			return;
		}
		List{RankRow} rows;
		rows.tinit(candidates.len);
		for (sz i = 0; i < candidates.len; i++) {
			FuzzyMatch m = fuzzy_match(clean, candidates[i]);
			if (m.matched) rows.push({ .index = i, .score = m.score, .len = candidates[i].len });
		}
		if (rows.len() > 1) quicksort(rows.array_view(), &compare_rank_rows);
		foreach (r : rows) out.push({ .index = r.index, .score = r.score });
	};
}

struct RankRow @private {
	sz index;
	int score;
	sz len;
}

fn int compare_rank_rows(RankRow a, RankRow b) @private {
	if (a.score != b.score) return a.score > b.score ? -1 : 1;
	if (a.len != b.len) return a.len < b.len ? -1 : 1;
	return a.index < b.index ? -1 : (a.index > b.index ? 1 : 0);
}

fn char ascii_lower(char c) @private => (c >= 'A' && c <= 'Z') ? (char)(c + ('a' - 'A')) : c;

fn bool is_ascii_space(char c) @private => c == ' ' || c == '\t' || c == '\n' || c == '\r';

fn bool is_path_sep(char c) @private => c == '/' || c == '\\';

fn bool is_word_sep(char c) @private => c == ' ' || c == '-' || c == '_' || c == '.' || c == ':';

fn String strip_query_space(String query) @private {
	sz count = 0;
	foreach (c : query) if (!is_ascii_space(c)) count++;
	if (count == query.len) return query;
	if (!count) return "";
	char[] buf = mem::temp_array(char, count);
	sz at = 0;
	foreach (c : query) if (!is_ascii_space(c)) buf[at++] = c;
	return (String)buf;
}

fn bool is_subsequence(String query, String candidate) @private {
	sz qi = 0;
	char q = ascii_lower(query[0]);
	foreach (c : candidate) {
		if (ascii_lower(c) == q) {
			qi++;
			if (qi == query.len) return true;
			q = ascii_lower(query[qi]);
		}
	}
	return false;
}

fn int[] compute_bonuses(String candidate, sz* basename_start) @private {
	sz last_sep = -1;
	foreach_r (i, c : candidate) {
		if (is_path_sep(c)) {
			last_sep = i;
			break;
		}
	}
	*basename_start = last_sep >= 0 ? last_sep + 1 : 0;

	int[] bonus = mem::temp_array(int, candidate.len);
	for (sz j = 0; j < candidate.len; j++) {
		int b = 0;
		if (j == 0) {
			b = FUZZY_START_BOUNDARY;
		} else {
			char prev = candidate[j - 1];
			char cur = candidate[j];
			if (is_path_sep(prev)) {
				b = FUZZY_PATH_BOUNDARY;
			} else if (is_word_sep(prev)) {
				b = FUZZY_WORD_BOUNDARY;
			} else if (cur >= 'A' && cur <= 'Z' && prev >= 'a' && prev <= 'z') {
				b = FUZZY_CAMEL_BOUNDARY;
			}
		}
		if (last_sep >= 0 && j > last_sep) b += FUZZY_BASENAME_BONUS;
		bonus[j] = b;
	}
	return bonus;
}

fn FuzzyMatch dp_match(String query, String candidate, List{sz}* positions) @private {
	sz q_len = query.len;
	sz c_len = candidate.len;
	sz basename_start = 0;
	int[] bonus = compute_bonuses(candidate, &basename_start);

	int[] prev_match = mem::temp_array(int, c_len);
	int[] cur_match = mem::temp_array(int, c_len);
	int[] gap_score = mem::temp_array(int, c_len);
	sz[] gap_from = mem::temp_array(sz, c_len);
	sz[] prev_col = positions ? mem::temp_array(sz, q_len * c_len) : (sz[]) { };

	char q0 = query[0];
	char q0_low = ascii_lower(q0);
	for (sz j = 0; j < c_len; j++) {
		if (ascii_lower(candidate[j]) == q0_low) {
			sz lead_dist = j >= basename_start ? j - basename_start : j;
			int lead = math::min((int)lead_dist, FUZZY_LEAD_PENALTY_CAP);
			int exact = candidate[j] == q0 ? FUZZY_EXACT_CASE : 0;
			prev_match[j] = FUZZY_BASE + bonus[j] + exact - lead;
		} else {
			prev_match[j] = FUZZY_NEG_INF;
		}
		if (positions) prev_col[j] = -1;
	}

	for (sz i = 1; i < q_len; i++) {
		// Precompute best gapped predecessor from row i - 1 for every ending index j.
		for (sz j = 0; j < c_len; j++) {
			int best = FUZZY_NEG_INF;
			sz from = -1;
			if (j > 0 && gap_score[j - 1] > FUZZY_NEG_INF) {
				best = gap_score[j - 1] - FUZZY_GAP_EXTEND;
				from = gap_from[j - 1];
			}
			if (j > 0 && prev_match[j - 1] > FUZZY_NEG_INF) {
				int start = prev_match[j - 1] - FUZZY_GAP_START;
				if (start >= best) {
					best = start;
					from = j - 1;
				}
			}
			gap_score[j] = best;
			gap_from[j] = from;
		}

		char qi = query[i];
		char qi_low = ascii_lower(qi);
		for (sz j = 0; j < c_len; j++) {
			cur_match[j] = FUZZY_NEG_INF;
			if (j < i || ascii_lower(candidate[j]) != qi_low) continue;
			int exact = candidate[j] == qi ? FUZZY_EXACT_CASE : 0;
			int base_gain = FUZZY_BASE + exact;

			int best = FUZZY_NEG_INF;
			sz from = -1;
			if (prev_match[j - 1] > FUZZY_NEG_INF) {
				int consec_bonus = math::max(FUZZY_CONSECUTIVE, bonus[j]);
				if (basename_start > 0 && j >= basename_start && consec_bonus == FUZZY_CONSECUTIVE) {
					consec_bonus += FUZZY_BASENAME_BONUS;
				}
				best = prev_match[j - 1] + base_gain + consec_bonus;
				from = j - 1;
			}
			if (gap_score[j - 1] > FUZZY_NEG_INF) {
				int gapped = gap_score[j - 1] + base_gain + bonus[j];
				if (gapped > best) {
					best = gapped;
					from = gap_from[j - 1];
				}
			}
			cur_match[j] = best;
			if (positions) prev_col[i * c_len + j] = from;
		}
		int[] tmp = prev_match;
		prev_match = cur_match;
		cur_match = tmp;
	}

	sz best_j = -1;
	int best_score = FUZZY_NEG_INF;
	for (sz j = q_len - 1; j < c_len; j++) {
		if (prev_match[j] > best_score) {
			best_score = prev_match[j];
			best_j = j;
		}
	}
	if (best_j < 0) return { .matched = false };

	if (positions) {
		sz[] rev = mem::temp_array(sz, q_len);
		sz col = best_j;
		for (sz i = q_len - 1; i >= 0; i--) {
			rev[i] = col;
			col = prev_col[i * c_len + col];
		}
		foreach (pos : rev) positions.push(pos);
	}
	int basename_len = (int)(c_len - basename_start);
	int len_penalty = basename_start > 0 ? basename_len + (int)(c_len / 4) : (int)(c_len / 2);
	return { .matched = true, .score = best_score - len_penalty };
}

fn FuzzyMatch greedy_match(String query, String candidate, List{sz}* positions) @private {
	sz qi = 0;
	sz prev = -1;
	int score = 0;
	for (sz j = 0; j < candidate.len && qi < query.len; j++) {
		if (ascii_lower(candidate[j]) != ascii_lower(query[qi])) continue;
		if (positions) positions.push(j);
		score += FUZZY_BASE;
		if (candidate[j] == query[qi]) score += FUZZY_EXACT_CASE;
		if (prev >= 0 && j == prev + 1) {
			score += FUZZY_CONSECUTIVE;
		} else if (prev >= 0) {
			score -= FUZZY_GAP_START + (int)(j - prev - 2) * FUZZY_GAP_EXTEND;
		}
		prev = j;
		qi++;
	}
	if (qi != query.len) {
		if (positions) positions.clear();
		return { .matched = false };
	}
	return { .matched = true, .score = score - (int)candidate.len };
}
