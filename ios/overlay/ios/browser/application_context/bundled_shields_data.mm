// Copyright 2026 Amplified Architect

#include "brave/ios/browser/application_context/bundled_shields_data.h"

#include <string>

#include "base/base_paths.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/path_service.h"
#include "base/task/thread_pool.h"
#include "brave/components/query_filter/browser/query_filter_data.h"
#include "brave/components/query_filter/common/constants.h"

namespace {

std::string ReadFile(const base::FilePath& path) {
  std::string contents;
  base::ReadFileToString(path, &contents);
  return contents;
}

void SetQueryFilters(const std::string& json) {
  query_filter::QueryFilterData::GetInstance()->PopulateDataFromComponent(json);
}

}  // namespace

BundledShieldsData::BundledShieldsData()
    : LocalDataFilesService(/*delegate=*/nullptr) {}

BundledShieldsData::~BundledShieldsData() = default;

void BundledShieldsData::Load() {
  const base::FilePath folder =
      base::PathService::CheckedGet(base::DIR_ASSETS).AppendASCII("shields");
  OnComponentReady(/*component_id=*/{}, folder, /*manifest=*/{});
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock()},
      base::BindOnce(&ReadFile,
                     folder.AppendASCII(query_filter::kQueryFilterJsonFile)),
      base::BindOnce(&SetQueryFilters));
}
