# The Meeting section's server half (S4, his note of 12/07; docs/meeting.md). The page draws the
# section from /api/course as it is; it needs one thing more, for a review's done mark: the
# reviews the student has written. The review's file is reviews/<stem>.md in the student's
# repository (the buildout's contract 4), read here from the root's reviews/ and, in the sample,
# also from its work/reviews/; each by its stem ("1-intr-3"), or by the lecture's id.
function reviews_done(t)
    out = String[]
    # Course mode: the student's repository is the root, so its reviews/ only (a nested work/ is
    # an ordinary folder there).
    dirs = course_mode() ? [joinpath(t.root, "reviews")] : [joinpath(t.root, "work", "reviews"), joinpath(t.root, "reviews")]
    for d in dirs
        isdir(d) || continue
        append!(out, [splitext(f)[1] for f in readdir(d) if endswith(f, ".md") && isfile(joinpath(d, f))])
    end
    return sort!(unique!(out))
end
course_field!(:reviewsdone, t -> reviews_done(t))
