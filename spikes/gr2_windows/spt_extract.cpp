// Extractor de árboles SpeedTree 4 (.spt) usando el SDK SpeedTreeRT del
// cliente canónico. Vuelca al LOD máximo ramas, frondas y hojas junto a las
// referencias de textura. Uso: spt_extract.exe input.spt output.json [seed]
#include "SpeedTreeRT.h"

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <locale>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace {

std::string JsonEscape(const std::string& value) {
    std::ostringstream out;
    out << std::hex << std::setfill('0');
    for (unsigned char ch : value) {
        switch (ch) {
            case '"': out << "\\\""; break;
            case '\\': out << "\\\\"; break;
            case '\n': out << "\\n"; break;
            case '\r': out << "\\r"; break;
            case '\t': out << "\\t"; break;
            default:
                if (ch < 0x20 || ch >= 0x80) {
                    out << "\\u00" << std::setw(2) << static_cast<unsigned int>(ch);
                } else {
                    out << static_cast<char>(ch);
                }
                break;
        }
    }
    return out.str();
}

std::vector<unsigned char> ReadInput(const fs::path& path) {
    std::ifstream input(path, std::ios::binary | std::ios::ate);
    if (!input) {
        throw std::runtime_error("cannot open input: " + path.string());
    }
    const std::streamoff length = input.tellg();
    if (length <= 0) {
        throw std::runtime_error("input is empty");
    }
    std::vector<unsigned char> bytes(static_cast<std::size_t>(length));
    input.seekg(0, std::ios::beg);
    input.read(reinterpret_cast<char*>(bytes.data()), length);
    if (!input) {
        throw std::runtime_error("short read");
    }
    return bytes;
}

void RequireFinite(float value, const char* context) {
    if (!std::isfinite(value)) {
        throw std::runtime_error(std::string(context) + " has a non-finite value");
    }
}

// Convierte los strips del SDK en una lista plana de triángulos.
std::vector<std::uint32_t> StripsToTriangles(
    const CSpeedTreeRT::SGeometry::SIndexed& indexed,
    unsigned short vertex_count) {
    std::vector<std::uint32_t> triangles;
    for (unsigned short strip = 0; strip < indexed.m_usNumStrips; ++strip) {
        const unsigned short length = indexed.m_pStripLengths[strip];
        const unsigned short* indices = indexed.m_pStrips[strip];
        for (unsigned short corner = 0; corner + 2 < length; ++corner) {
            std::uint32_t a = indices[corner];
            std::uint32_t b = indices[corner + 1];
            std::uint32_t c = indices[corner + 2];
            if (a == b || b == c || a == c) {
                continue;  // degenerado de unión de strips
            }
            if (a >= vertex_count || b >= vertex_count || c >= vertex_count) {
                throw std::runtime_error("strip index out of range");
            }
            if (corner % 2 == 0) {
                triangles.push_back(a);
                triangles.push_back(b);
                triangles.push_back(c);
            } else {
                triangles.push_back(b);
                triangles.push_back(a);
                triangles.push_back(c);
            }
        }
    }
    return triangles;
}

void WriteFloatArray(std::ostream& out, const float* values, std::size_t count) {
    out << '[';
    for (std::size_t index = 0; index < count; ++index) {
        if (index != 0) out << ", ";
        RequireFinite(values[index], "geometry component");
        out << values[index];
    }
    out << ']';
}

void WriteIndexed(
    std::ostream& out,
    const char* label,
    const CSpeedTreeRT::SGeometry::SIndexed& indexed) {
    const unsigned short vertex_count = indexed.m_usVertexCount;
    std::vector<std::uint32_t> triangles;
    if (vertex_count > 0 && indexed.m_usNumStrips > 0 && indexed.m_pStrips != nullptr) {
        triangles = StripsToTriangles(indexed, vertex_count);
    }
    out << "  \"" << label << "\": {\"vertex_count\": " << vertex_count
        << ", \"positions\": ";
    if (indexed.m_pCoords != nullptr && vertex_count > 0) {
        WriteFloatArray(out, indexed.m_pCoords, 3u * vertex_count);
    } else {
        out << "[]";
    }
    out << ", \"normals\": ";
    if (indexed.m_pNormals != nullptr && vertex_count > 0) {
        WriteFloatArray(out, indexed.m_pNormals, 3u * vertex_count);
    } else {
        out << "[]";
    }
    out << ", \"texcoords0\": ";
    if (indexed.m_pTexCoords0 != nullptr && vertex_count > 0) {
        WriteFloatArray(out, indexed.m_pTexCoords0, 2u * vertex_count);
    } else {
        out << "[]";
    }
    out << ", \"indices\": [";
    for (std::size_t index = 0; index < triangles.size(); ++index) {
        if (index != 0) out << ", ";
        out << triangles[index];
    }
    out << "]}";
}

void WriteLeaves(
    std::ostream& out,
    const char* label,
    const CSpeedTreeRT::SGeometry::SLeaf& leaves) {
    const unsigned short leaf_count = leaves.m_usLeafCount;
    out << "  \"" << label << "\": {\"leaf_count\": " << leaf_count
        << ", \"centers\": ";
    if (leaves.m_pCenterCoords != nullptr && leaf_count > 0) {
        WriteFloatArray(out, leaves.m_pCenterCoords, 3u * leaf_count);
    } else {
        out << "[]";
    }
    out << ", \"map_indices\": [";
    for (unsigned short leaf = 0; leaf < leaf_count; ++leaf) {
        if (leaf != 0) out << ", ";
        out << static_cast<int>(
            leaves.m_pLeafMapIndices != nullptr ? leaves.m_pLeafMapIndices[leaf] : 0);
    }
    out << "], \"cards\": [";
    for (unsigned short leaf = 0; leaf < leaf_count; ++leaf) {
        if (leaf != 0) out << ", ";
        out << "{\"coords\": ";
        if (leaves.m_pLeafMapCoords != nullptr
            && leaves.m_pLeafMapCoords[leaf] != nullptr) {
            WriteFloatArray(out, leaves.m_pLeafMapCoords[leaf], 16);
        } else {
            out << "[]";
        }
        out << ", \"texcoords\": ";
        if (leaves.m_pLeafMapTexCoords != nullptr
            && leaves.m_pLeafMapTexCoords[leaf] != nullptr) {
            WriteFloatArray(out, leaves.m_pLeafMapTexCoords[leaf], 8);
        } else {
            out << "[]";
        }
        out << '}';
    }
    out << "]}";
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 3 && argc != 4) {
        std::cerr << "Usage: spt_extract.exe input.spt output.json [seed]\n";
        return 1;
    }
    try {
        const fs::path input_path = argv[1];
        const fs::path json_path = argv[2];
        const unsigned int seed = argc == 4
            ? static_cast<unsigned int>(std::stoul(argv[3]))
            : 1u;

        std::vector<unsigned char> bytes = ReadInput(input_path);
        CSpeedTreeRT tree;
        // Misma secuencia que CSpeedTreeWrapper::LoadTree del cliente.
        tree.SetTextureFlip(true);
        if (!tree.LoadTree(bytes.data(), static_cast<unsigned int>(bytes.size()))) {
            throw std::runtime_error(
                std::string("LoadTree failed: ")
                + (CSpeedTreeRT::GetCurrentError() != nullptr
                       ? CSpeedTreeRT::GetCurrentError()
                       : "unknown"));
        }
        if (!tree.Compute(NULL, seed)) {
            throw std::runtime_error(
                std::string("Compute failed: ")
                + (CSpeedTreeRT::GetCurrentError() != nullptr
                       ? CSpeedTreeRT::GetCurrentError()
                       : "unknown"));
        }

        CSpeedTreeRT::SGeometry geometry;
        tree.GetGeometry(geometry, SpeedTree_AllGeometry, 0, 0, 0);

        CSpeedTreeRT::STextures textures;
        tree.GetTextures(textures);

        float size = 0.0f;
        float variance = 0.0f;
        tree.GetTreeSize(size, variance);

        std::ofstream out(json_path, std::ios::binary);
        if (!out) {
            throw std::runtime_error("cannot create JSON: " + json_path.string());
        }
        out.imbue(std::locale::classic());
        out << std::setprecision(9);
        out << "{\n"
            << "  \"input\": \"" << JsonEscape(input_path.string()) << "\",\n"
            << "  \"kind\": \"speedtree\",\n"
            << "  \"coordinate_policy\": \"raw_speedtree\",\n"
            << "  \"texture_flip\": true,\n"
            << "  \"seed\": " << seed << ",\n"
            << "  \"size\": " << size << ",\n"
            << "  \"size_variance\": " << variance << ",\n";
        WriteIndexed(out, "branches", geometry.m_sBranches);
        out << ",\n";
        WriteIndexed(out, "fronds", geometry.m_sFronds);
        out << ",\n";
        WriteLeaves(out, "leaves", geometry.m_sLeaves0);
        out << ",\n  \"textures\": {\"branch\": \""
            << JsonEscape(
                   textures.m_pBranchTextureFilename != nullptr
                       ? textures.m_pBranchTextureFilename
                       : "")
            << "\", \"leaves\": [";
        for (unsigned int index = 0; index < textures.m_uiLeafTextureCount; ++index) {
            if (index != 0) out << ", ";
            out << '"'
                << JsonEscape(
                       textures.m_pLeafTextureFilenames[index] != nullptr
                           ? textures.m_pLeafTextureFilenames[index]
                           : "")
                << '"';
        }
        out << "], \"fronds\": [";
        for (unsigned int index = 0; index < textures.m_uiFrondTextureCount; ++index) {
            if (index != 0) out << ", ";
            out << '"'
                << JsonEscape(
                       textures.m_pFrondTextureFilenames[index] != nullptr
                           ? textures.m_pFrondTextureFilenames[index]
                           : "")
                << '"';
        }
        out << "], \"composite\": \""
            << JsonEscape(
                   textures.m_pCompositeFilename != nullptr
                       ? textures.m_pCompositeFilename
                       : "")
            << "\"}\n}\n";
        if (!out) {
            throw std::runtime_error("write failed");
        }
        std::cout << "Exported tree: branches=" << geometry.m_sBranches.m_usVertexCount
                  << " fronds=" << geometry.m_sFronds.m_usVertexCount
                  << " leaves=" << geometry.m_sLeaves0.m_usLeafCount << '\n';
        return 0;
    } catch (const std::exception& error) {
        std::cerr << "spt_extract: " << error.what() << '\n';
        return 2;
    }
}
