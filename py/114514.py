from functools import lru_cache
from fractions import Fraction
from collections import defaultdict

s = "114514"

# 返回区间 s[l:r] 能构成的所有表达式
# 每个元素为：(表达式字符串, 有理数值, 根运算符优先级, 根运算符)
# 叶子优先级设为 3；+,- 为 1；*,/ 为 2
@lru_cache(None)
def dfs(l, r):
    res = set()

    # 整个区间拼成一个数字
    num_str = s[l:r]
    if not (len(num_str) > 1 and num_str[0] == '0'):
        res.add((num_str, Fraction(int(num_str), 1), 3, None))

    # 以某个运算符作为根，将区间拆成左右两部分
    for mid in range(l + 1, r):
        lefts = dfs(l, mid)
        rights = dfs(mid, r)

        for le, lv, lp, lo in lefts:
            for re, rv, rp, ro in rights:
                for op in "+-*/":
                    if op == "/" and rv == 0:
                        continue

                    if op == "+":
                        value = lv + rv
                        prio = 1
                    elif op == "-":
                        value = lv - rv
                        prio = 1
                    elif op == "*":
                        value = lv * rv
                        prio = 2
                    else:
                        value = lv / rv
                        prio = 2

                    def wrap(expr, child_prio, is_right):
                        # 叶子不需要括号
                        if child_prio == 3:
                            return expr
                        # 子表达式优先级更高，不需要括号
                        if child_prio > prio:
                            return expr
                        # 子表达式优先级更低，需要括号
                        if child_prio < prio:
                            return "(" + expr + ")"
                        # 同优先级：
                        # 左结合，因此左子不加括号，右子加括号
                        return "(" + expr + ")" if is_right else expr

                    left_expr = wrap(le, lp, False)
                    right_expr = wrap(re, rp, True)
                    expr = left_expr + op + right_expr

                    res.add((expr, value, prio, op))

    return tuple(res)


answer = 0

# 等号只能放在相邻数字之间
for k in range(1, len(s)):
    left_map = defaultdict(set)
    right_map = defaultdict(set)

    for expr, value, prio, op in dfs(0, k):
        left_map[value].add(expr)

    for expr, value, prio, op in dfs(k, len(s)):
        right_map[value].add(expr)

    common_values = left_map.keys() & right_map.keys()
    for value in common_values:
        answer += len(left_map[value]) * len(right_map[value])

print(answer)