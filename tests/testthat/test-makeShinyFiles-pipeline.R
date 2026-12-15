test_that("makeShinyFiles writes every data file for a single dataset", {
  seu <- test_seurat()
  scConf <- createConfig(seu, meta.to.include = c("group", "donor"))
  dir <- tempfile("shinyApp")

  makeShinyFiles(seu, scConf,
    assay = "RNA", shiny.prefix = "sc1",
    shiny.dir = dir
  )

  expected <- paste0(dir, "/sc1", c(
    "conf.qs2.rds", "meta.qs2.rds",
    "gene.qs2.rds", "dimr.qs2.rds",
    "def.qs2.rds", "assay_RNA.h5"
  ))
  expect_true(all(file.exists(expected)))

  sc1def <- qs2::qs_read(paste0(dir, "/sc1def.qs2.rds"))
  expect_true(sc1def$gene1[["RNA"]] %in% rownames(seu))
})

# For Biowulf test runs, follow the repository instructions in AGENTS.md.
test_that("makeShinyFiles preserves a single-feature ADT assay", {
  seu <- test_seurat()
  adt <- matrix(seq_len(ncol(seu)), nrow = 1L,
    dimnames = list("Protein1", colnames(seu))
  )
  seu[["ADT"]] <- SeuratObject::CreateAssayObject(data = adt)
  scConf <- createConfig(seu, meta.to.include = c("group", "donor"))
  dir <- tempfile("shinyApp")

  makeShinyFiles(seu, scConf,
    assay = c("RNA", "ADT"), shiny.prefix = "sc1",
    shiny.dir = dir, chunkSize = nrow(seu) - 1L
  )

  meta <- qs2::qs_read(file.path(dir, "sc1meta.qs2.rds"))
  h5 <- hdf5r::H5File$new(file.path(dir, "sc1assay_ADT.h5"))
  tryCatch({
    data <- h5[["grp/data"]]
    expect_equal(data$dims, c(1L, ncol(seu)))
    expect_equal(data[, , drop = FALSE], unname(adt[, meta$cellID, drop = FALSE]))
  }, finally = h5$close_all())

  h5 <- hdf5r::H5File$new(file.path(dir, "sc1assay_RNA.h5"))
  tryCatch({
    rna <- SeuratObject::LayerData(seu, assay = "RNA", layer = "data")
    expect_equal(
      h5[["grp/data"]][, , drop = FALSE],
      unname(as.matrix(rna[, meta$cellID, drop = FALSE])),
      tolerance = 1e-6
    )
  }, finally = h5$close_all())
})

test_that("makeShinyCodes works for a single dataset without shiny.headers", {
  # Regression test: shiny.headers used to have no default, so this call
  # errored with "argument \"shiny.headers\" is missing, with no default"
  # even though shiny.headers is documented as ignored for one dataset.
  seu <- test_seurat()
  scConf <- createConfig(seu, meta.to.include = c("group", "donor"))
  dir <- tempfile("shinyApp")
  makeShinyFiles(seu, scConf,
    assay = "RNA", shiny.prefix = "sc1",
    shiny.dir = dir
  )

  expect_no_error(
    makeShinyCodes(
      shiny.title = "Test app", shiny.prefix = "sc1",
      shiny.dir = dir
    )
  )
  expect_true(all(file.exists(paste0(dir, "/", c(
    "ui.R", "server.R",
    "shinyFunc.R"
  )))))
})

test_that("makeShinyCodes requires shiny.headers to match multiple prefixes", {
  seu <- test_seurat()
  scConf <- createConfig(seu, meta.to.include = c("group", "donor"))
  dir <- tempfile("shinyApp")
  makeShinyFiles(seu, scConf,
    assay = "RNA", shiny.prefix = "sc1",
    shiny.dir = dir
  )
  makeShinyFiles(seu, scConf,
    assay = "RNA", shiny.prefix = "sc2",
    shiny.dir = dir
  )

  expect_error(
    makeShinyCodes(
      shiny.title = "Test app", shiny.prefix = c("sc1", "sc2"),
      shiny.headers = "only one", shiny.dir = dir
    ),
    "length of shiny.prefix and shiny.headers does not match"
  )

  expect_no_error(
    makeShinyCodes(
      shiny.title = "Test app", shiny.prefix = c("sc1", "sc2"),
      shiny.headers = c("One", "Two"), shiny.dir = dir
    )
  )
})

test_that("makeShinyCodes errors clearly when the data files are missing", {
  dir <- tempfile("shinyApp")
  dir.create(dir)
  expect_error(
    makeShinyCodes(
      shiny.title = "Test app", shiny.prefix = "sc1",
      shiny.dir = dir
    ),
    "files missing for sc1 dataset"
  )
})

test_that("makeShinyFiles errors on a precomputed DEG path that does not exist", {
  # Regression test: the missing-file branch called an undefined err()
  # function, so this used to fail with "could not find function \"err\""
  # instead of a clear, catchable error naming the bad path.
  seu <- test_seurat()
  scConf <- createConfig(seu, meta.to.include = c("group", "donor"))
  dir <- tempfile("shinyApp")

  expect_error(
    makeShinyFiles(seu, scConf,
      assay = "RNA", shiny.prefix = "sc1",
      shiny.dir = dir,
      precomputed.deg = "does_not_exist.csv",
      clusters = c("0", "1")
    ),
    "Precomputed DEG file not found"
  )
})

test_that("makeShinyFiles rejects unsupported object types", {
  # Regression test: the dispatcher had no final else/stop, so an
  # unsupported object silently did nothing and returned NULL.
  expect_error(
    makeShinyFiles("not-a-seurat-object.rds", data.table::data.table()),
    "Only Seurat/ArchR objects"
  )
})

test_that("each marker set keeps its own rows and dropdown label", {
  seu <- test_seurat()
  conf <- createConfig(seu, meta.to.include = c("group", "donor"))
  dir <- tempfile("markers")
  dir.create(dir)
  paths <- file.path(dir, c("markers_t.tsv", "markers_wilcox.tsv"))
  for (i in seq_along(paths)) {
    markers <- data.frame(
      gene = paste0("Gene", i), cluster = "A", avg_log2FC = i,
      pct.1 = 0.8, pct.2 = 0.1, p_val = 0.01, p_val_adj = 0.05
    )
    write.table(markers, paths[i], sep = "\t", quote = FALSE, row.names = FALSE)
  }
  makeShinyFiles(seu, conf, shiny.dir = dir, precomputed.deg = paths, clusters = "group")
  methods <- qs2::qs_read(file.path(dir, "sc1def.qs2.rds"))$DEGmethods
  expect_identical(names(methods), c("t", "wilcox"))
  h5 <- hdf5r::H5File$new(file.path(dir, "sc1deg.h5"), mode = "r")
  tryCatch({
    expect_identical(h5[[methods[["t"]]]][["gene"]][], "Gene1")
    expect_identical(h5[[methods[["wilcox"]]]][["gene"]][], "Gene2")
  }, finally = h5$close_all())
})
