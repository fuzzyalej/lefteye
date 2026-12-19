# Move the blog to a static site

The blog runs on a content system that nobody has updated since 2023. This plan moves every post to a markdown file in the repository, and builds the site on each push. Readers get **the same pages at the same addresses**, and writers get a pull request instead of a password. The [migration notes](notes/migration.md) list every page we checked.

> [!NOTE]
> Comments stay off during the move. We decide on them after launch.

## Before the switch

- [x] Export all 214 posts to markdown
- [x] Check that every image still loads
- [ ] Redirect the old tag pages
- [ ] Show the writers the new workflow

## Build times

| Site | Pages | Build |
|---|---:|---:|
| Blog | 214 | 9 s |
| Docs | 1,380 | 41 s |
| Help center | 96 | 4 s |

## Try it on your Mac

```sh
git clone https://git.example.com/web/blog.git
cd blog
make serve
```
