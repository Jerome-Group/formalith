import Mathlib.GroupTheory.QuotientGroup.Defs

variable {G : Type*} [Group G] {H : Subgroup G} [H.Normal]

theorem independent_of_representatives (a b h k : G)
    (hh : h ∈ H) (hk : k ∈ H) :
    (((a * h) * (b * k) : G) : G ⧸ H) = ((a * b : G) : G ⧸ H) := by
  simp only [QuotientGroup.mk_mul, (QuotientGroup.eq_one_iff h).mpr hh,
    (QuotientGroup.eq_one_iff k).mpr hk, mul_one]
