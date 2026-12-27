# Library Catalog

Every entry of `CHESSLibrary` and of the other public libraries that the catalog tool loads. The search box matches all kinds on
name, display name, alias, catalog number and PubChem ID. Each table has its own filter, and a column header sorts
by that column.

A page that also lists a private library is built on a lab computer with the same script:

```bash
julia CHESSLibrary/tools/build_catalog.jl -o ~/chess_catalog.html ~/path/to/LabLibrary
```

```@raw html
<link rel="stylesheet" href="../../assets/catalog/catalog.css">
<style>#documenter .docs-main { max-width: 100%; }</style>
<div id="chess-catalog"></div>
<script src="../../assets/catalog/catalog-data.js"></script>
<script src="../../assets/catalog/catalog.js"></script>
```
