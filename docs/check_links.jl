# Checks the links of the assembled sites: every link to a page under `base_url`, or relative link, must name a
# file that exists, and every fragment must name an id on that page.

unescape_html(s) = replace(s, "&amp;" => "&", "&lt;" => "<", "&gt;" => ">", "&quot;" => "\"", "&#39;" => "'")
percent_decode(s) = String(replace(codeunits(s) |> collect |> String, r"%[0-9A-Fa-f]{2}" => x -> String([parse(UInt8, x[2:3]; base=16)])))

# Files that deploydocs adds to the gh-pages branch, which a local build does not have.
const DEPLOY_FILES = ("versions.js", "siteinfo.js", "copy_button.js")

function check_links(out, base_url)
    ids = Dict{String,Set{String}}()
    page_ids(file) = get!(ids, file) do
        Set(unescape_html(m[1]) for m in eachmatch(r"\bid=\"([^\"]*)\"", read(file, String)))
    end
    broken = String[]
    for (dir, _, files) in walkdir(out), name in files
        endswith(name, ".html") || continue
        page = joinpath(dir, name)
        html = replace(read(page, String), r"<script\b[^>]*>.*?</script>"s => "")
        for m in eachmatch(r"<(?:a|img|link)\b[^>]*?\s(?:href|src)=\"([^\"]*)\"", html)
            link = unescape_html(m[1])
            path, fragment = (split(link, '#'; limit=2)..., "")[1:2]
            path = first(split(path, '?'; limit=2))
            if startswith(path, base_url)
                target = joinpath(out, percent_decode(path[ncodeunits(base_url)+1:end]))
            elseif occursin(r"^([a-z][a-z0-9+.-]*:|//)"i, link)
                continue
            elseif startswith(path, "/")
                push!(broken, "$(relpath(page, out)): $link is relative to the server root")
                continue
            else
                target = isempty(path) ? page : normpath(joinpath(dir, percent_decode(path)))
            end
            basename(target) in DEPLOY_FILES && continue
            isdir(target) && (target = joinpath(target, "index.html"))
            if !isfile(target)
                push!(broken, "$(relpath(page, out)): $link")
            elseif !isempty(fragment) && endswith(target, ".html")
                (fragment in page_ids(target) || percent_decode(fragment) in page_ids(target)) ||
                    push!(broken, "$(relpath(page, out)): $link (no such anchor)")
            end
        end
    end
    return sort!(unique!(broken))
end
