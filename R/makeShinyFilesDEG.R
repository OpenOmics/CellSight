#' Generate data files required for shiny app (scRNA type data)
#'
#' Generate data files required for shiny app, specifically scRNA-seq data
#' Six files will be generated, namely
#' (i) the CellSight config \code{prefix_conf.qs2.rds},
#' (ii) the single-cell metadata \code{prefix_meta.qs2.rds},
#' (iii) the single-cell assays \code{prefix_assay_X.h5},
#' (iv) the feature mapping object config \code{prefix_gene.qs2.rds},
#' (v) the dimension reduction embeddings \code{prefix_dimr.qs2.rds} and
#' (vi) the defaults for the Shiny app \code{prefix_def.qs2.rds}.
#' A prefix is specified for each set of files to allow for multiple
#' single-cell datasets in a single Shiny app.
#'
#' @param obj input Seurat (v3+) object or input file path for h5ad file
#' @param scConf CellSight config data.table
#' @param gex.assay assay(s) in single-cell data object to use. Multiple assays
#'   can now be incorporated and all assays are used by default (with the first
#'   assay being the default assay), which must match one of the following:
#'   \itemize{
#'     \item{Seurat objects}: "RNA" or "integrated" assay,
#'       default is "RNA"
#'     \item{h5ad files}: "X" or any assay in "layers",
#'       default is "X"
#'   }
#' @param gex.slot slot in single-cell assay to plot. This is only used
#'   for Seurat objects (v3+). Default is to use the "data" slot
#' @param dimred.to.use specify the dimension reduction to use. Default is to
#'   use all except PCA
#' @param shiny.prefix specify file prefix
#' @param shiny.dir specify directory to create the shiny app in
#' @param default.gene1 specify primary default gene to show, which be present
#'   in the default assay for Seurat or X layer in scanpy h5ad
#' @param default.gene2 specify secondary default gene to show, which be present
#'   in the default assay for Seurat or X layer in scanpy h5ad
#' @param default.multigene character vector specifying default genes to
#'   show in bubbleplot / heatmap, which be present
#'   in the default assay for Seurat or X layer in scanpy h5ad
#' @param default.dimred character vector specifying the two default dimension
#'   reductions. Default is to use UMAP if not TSNE embeddings
#' @param chunkSize number of genes written to h5file at any one time. Lower
#'   this number to reduce memory consumption. Should not be less than 10
#'
#' @return data files required for shiny app
#'
#' @author John F. Ouyang
#'
#' @import data.table hdf5r reticulate hdf5r
#' @importFrom qs2 qs_save qs_read
#'
#' @examples
#' if (requireNamespace("Seurat", quietly = TRUE) &&
#'     requireNamespace("SeuratObject", quietly = TRUE)) {
#'   set.seed(1)
#'   counts <- matrix(rpois(20 * 30, 5), nrow = 20, ncol = 30,
#'                     dimnames = list(paste0("Gene", 1:20), paste0("Cell", 1:30)))
#'   seu <- Seurat::CreateSeuratObject(counts = counts, min.cells = 0, min.features = 0)
#'   seu$grp <- factor(rep(c("A", "B"), 15))
#'   seu <- Seurat::NormalizeData(seu, verbose = FALSE)
#'   seu <- Seurat::FindVariableFeatures(seu, nfeatures = 10, verbose = FALSE)
#'   seu <- Seurat::ScaleData(seu, verbose = FALSE)
#'   seu <- Seurat::RunPCA(seu, npcs = 3, verbose = FALSE)
#'   seu <- Seurat::RunUMAP(seu, dims = 1:3, n.neighbors = 5, verbose = FALSE)
#'
#'   scConf <- createConfig(seu, meta.to.include = c("orig.ident", "grp"))
#'   appdir <- tempfile()
#'   makeShinyFiles(seu, scConf, shiny.prefix = "sc1", shiny.dir = appdir)
#'
#'   # A precomputed marker-gene table, as produced by Seurat::FindAllMarkers()
#'   markers <- data.frame(
#'     p_val = 0.01, avg_log2FC = 1, pct.1 = 0.5, pct.2 = 0.1,
#'     p_val_adj = 0.05, cluster = c("A", "B"), gene = c("Gene1", "Gene2")
#'   )
#'   deg_path <- tempfile(fileext = ".tsv")
#'   write.table(markers, deg_path, sep = "\t", row.names = FALSE, quote = FALSE)
#'
#'   makeShinyFilesDEG(seu, scConf, shiny.dir = appdir, shiny.prefix = "sc1",
#'                     precomputed.deg = deg_path, clusters = "grp")
#' }
#'
#' @export
makeShinyFilesDEG <- function(
    obj,
    scConf,
    shiny.dir,
    shiny.prefix,
    precomputed.deg,
    clusters,
    chunkSize = 500) {
  if (!clusters %in% names(obj@meta.data)) {
    stop(paste0('"', clusters, '" not found in Seurat object meta data!'))
  }
  defs_file <- paste0(shiny.dir, "/", shiny.prefix, "def.qs2.rds")
  if (!file.exists(defs_file)) {
    stop(paste0(shiny.dir, "/", shiny.prefix, "def.qs2.rds does not exist! Cannot create DEG data"))
  }
  # Validate that the clusters column exists in scConf (i.e. it was not filtered out)
  if (!clusters %in% scConf$ID && !clusters %in% scConf$UI) {
    stop(
      "Cluster label '", clusters, "' was not included in the CellSight config (sc1conf). ",
      "It may have been removed by metadata filtering (rmmeta/unsupported assay pattern). ",
      "Please ensure this column is retained in the config."
    )
  }

  labels <- sub("^markers_(.+)$", "\\1", tools::file_path_sans_ext(basename(precomputed.deg)))
  labels <- make.unique(labels)
  keys <- paste0("markergenes_", seq_along(labels))
  keys[1] <- "markergenes"  # Also readable by single-table apps.

  deg_file <- file.path(shiny.dir, paste0(shiny.prefix, "deg.h5"))
  staged <- tempfile(tmpdir = shiny.dir)
  on.exit(unlink(staged), add = TRUE)
  clustermap <- obj@meta.data[, c("orig.ident", clusters), drop = FALSE]
  write_df_chunked_hdf5r(clustermap, staged, key = "cell2cluster", quiet = TRUE)

  meta_clusters <- sort(unique(as.character(obj@meta.data[[clusters]])))
  for (i in seq_along(precomputed.deg)) {
    path <- precomputed.deg[[i]]
    markergenes <- read_marker_table(path, clusters, meta_clusters)
    write_df_chunked_hdf5r(markergenes, staged, key = keys[i], quiet = TRUE)
  }
  if (!file.rename(staged, deg_file)) {
    stop("Failed to save marker tables to ", deg_file)
  }
  defs <- qs_read(defs_file)
  defs$DEG <- clusters
  defs$DEGmethods <- setNames(keys, labels)
  qs_save(defs, defs_file)
}

read_marker_table <- function(path, clusters, meta_clusters) {
  # read in markergenes
  markergenes <- tryCatch(
    {
      # Try tab-separated first
      read.table(path,
        header = TRUE, sep = "\t",
        stringsAsFactors = FALSE, quote = "\""
      )
    },
    error = function(e) {
      # Fall back to whitespace-separated
      read.table(path,
        header = TRUE, sep = "",
        stringsAsFactors = FALSE, quote = "\""
      )
    }
  )

  # Verify we got the expected columns
  expected_cols <- c("p_val", "avg_log2FC", "pct.1", "pct.2", "p_val_adj", "cluster", "gene")
  if (ncol(markergenes) == 1 || !all(expected_cols %in% colnames(markergenes))) {
    stop(
      "Failed to parse marker genes file ", path, ". Expected columns: ",
      paste(expected_cols, collapse = ", ")
    )
  }

  # Validate DEG cluster levels match metadata cluster levels
  deg_clusters <- sort(unique(as.character(markergenes$cluster)))
  if (!all(deg_clusters %in% meta_clusters)) {
    missing <- setdiff(deg_clusters, meta_clusters)
    stop(
      "DEG markers contain cluster(s) not found in metadata column '", clusters, "': ",
      paste(missing, collapse = ", "),
      "\n  DEG clusters: ", paste(deg_clusters, collapse = ", "),
      "\n  Metadata clusters: ", paste(meta_clusters, collapse = ", ")
    )
  }

  if (!nrow(markergenes)) stop("Marker table is empty: ", path)
  markergenes
}
